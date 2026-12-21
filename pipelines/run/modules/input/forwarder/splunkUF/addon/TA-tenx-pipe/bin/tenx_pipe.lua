-- Fluent Bit filter: turns each record the Receivers return into one <event> element of
-- Splunk's XML streaming format. A compact event becomes the event text with its source file;
-- a template record becomes its JSON text.

local XML = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ["\r"] = "&#13;" }

local function xml(s)
  return (tostring(s):gsub("[&<>\r]", XML))
end

local JSON = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
               ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function json_string(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return JSON[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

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

function to_xml(tag, ts, record)
  local stanza, host, index = record._tenx_stanza, record._tenx_host, record._tenx_index
  if not stanza then return -1, ts, record end
  record._tenx_stanza, record._tenx_host, record._tenx_index = nil, nil, nil

  local data, source
  if tag == "tenx.tenx-template" then
    data = json(record)
  else
    data, source = record.log, record.source
    if data == nil then return -1, ts, record end
  end

  local out = { '<event stanza="', xml(stanza), '"><time>',
                string.format("%d.%06d", ts.sec, math.floor(ts.nsec / 1000)), "</time>" }
  if host then out[#out + 1] = "<host>" .. xml(host) .. "</host>" end
  if index then out[#out + 1] = "<index>" .. xml(index) .. "</index>" end
  if source then out[#out + 1] = "<source>" .. xml(source) .. "</source>" end
  out[#out + 1] = "<data>" .. xml(data) .. "</data></event>"
  return 1, ts, { _tenx_xml = table.concat(out) }
end
