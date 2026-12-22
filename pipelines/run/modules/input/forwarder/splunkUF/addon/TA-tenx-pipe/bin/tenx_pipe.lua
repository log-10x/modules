-- Fluent Bit filter: turns each record the Receivers return into one <event> element of
-- Splunk's XML streaming format. A compact event becomes the event text with its source file;
-- a template record becomes its JSON text.

local XML = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }

-- A control character other than tab and newline becomes a character reference, which
-- splunkd reads back as the character itself.
local function xml_char(c)
  return XML[c] or string.format("&#%d;", c:byte())
end

local function hex(s)
  return (s:gsub(".", function(c) return string.format("\\x%02X", c:byte()) end))
end

-- Splunk reads the stream as UTF-8 and cannot carry NUL. Each byte that does not belong to a
-- valid UTF-8 sequence, NUL, and the noncharacters U+FFFE and U+FFFF become \xHH text, the
-- form the forwarder's file monitor gives such bytes.
local function utf8_valid(s)
  if not s:find("[%z\128-\255]") then return s end
  local out, i, n = {}, 1, #s
  while i <= n do
    local b, len = s:byte(i), 0
    local lo, hi = 0x80, 0xBF
    if b == 0 then len = 0
    elseif b < 0x80 then len = 1
    elseif b >= 0xC2 and b <= 0xDF then len = 2
    elseif b >= 0xE0 and b <= 0xEF then
      len = 3
      if b == 0xE0 then lo = 0xA0 elseif b == 0xED then hi = 0x9F end
    elseif b >= 0xF0 and b <= 0xF4 then
      len = 4
      if b == 0xF0 then lo = 0x90 elseif b == 0xF4 then hi = 0x8F end
    end
    local ok = len > 0 and i + len - 1 <= n
    if ok and len > 1 then
      local c = s:byte(i + 1)
      ok = c >= lo and c <= hi
      for j = i + 2, i + len - 1 do
        if ok then c = s:byte(j); ok = c >= 0x80 and c <= 0xBF end
      end
    end
    if ok and len == 3 and b == 0xEF and s:byte(i + 1) == 0xBF and s:byte(i + 2) >= 0xBE then
      out[#out + 1] = hex(s:sub(i, i + 2)); i = i + 3
    elseif ok then out[#out + 1] = s:sub(i, i + len - 1); i = i + len
    else out[#out + 1] = hex(s:sub(i, i)); i = i + 1 end
  end
  return table.concat(out)
end

local function xml(s)
  return (utf8_valid(tostring(s)):gsub("[&<>\1-\8\11-\31]", xml_char))
end

local JSON = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
               ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function json_string(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return JSON[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

-- Template records hold strings only; numbers past 2^53, empty arrays and nil values do not
-- occur in them and are not kept exactly.
local function json(v)
  local t = type(v)
  if t == "string" then return json_string(v) end
  if t == "number" then
    if v == math.floor(v) and math.abs(v) < 2^53 then return string.format("%d", v) end
    return string.format("%.17g", v)
  end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" then return "null" end
  if #v > 0 then
    local out = {}
    for i = 1, #v do out[i] = json(v[i]) end
    return "[" .. table.concat(out, ",") .. "]"
  end
  local out = {}
  for k, x in pairs(v) do
    out[#out + 1] = json_string(tostring(k)) .. ":" .. json(x)
  end
  return "{" .. table.concat(out, ",") .. "}"
end

-- Before the Receiver: the Receiver refuses a batch of records that holds invalid UTF-8, so
-- such bytes become \xHH text here, and a multi-line event joined by Fluent Bit loses the
-- newline of its last line.
function prepare(tag, ts, record)
  local log = record.log
  if type(log) ~= "string" then return 0, ts, record end
  local fixed = utf8_valid(log)
  if fixed:sub(-1) == "\n" then fixed = fixed:sub(1, -2) end
  if fixed == log then return 0, ts, record end
  record.log = fixed
  return 2, ts, record
end

function to_xml(tag, ts, record)
  -- The Receiver's own notice that it connected to this port.
  if tag == "tenx.tenx-stdout" then return -1, ts, record end
  local stanza, host, index = record._tenx_stanza, record._tenx_host, record._tenx_index
  if not stanza then
    io.stderr:write("tenx_pipe: dropped a record with tag ", tostring(tag), " that matches no stanza\n")
    return -1, ts, record
  end
  record._tenx_stanza, record._tenx_host, record._tenx_index = nil, nil, nil

  local data, source
  if tag == "tenx.tenx-template" then
    data = json(record)
  else
    data, source = record.log, record.source
    if data == nil then
      io.stderr:write("tenx_pipe: dropped a record of ", stanza, " that has no log field\n")
      return -1, ts, record
    end
  end

  local out = { '<event stanza="', xml(stanza), '"><time>',
                string.format("%d.%06d", ts.sec, math.floor(ts.nsec / 1000)), "</time>" }
  if host then out[#out + 1] = "<host>" .. xml(host) .. "</host>" end
  if index then out[#out + 1] = "<index>" .. xml(index) .. "</index>" end
  if source then out[#out + 1] = "<source>" .. xml(source) .. "</source>" end
  out[#out + 1] = "<data>" .. xml(data) .. "</data></event>"
  return 1, ts, { _tenx_xml = table.concat(out) }
end
