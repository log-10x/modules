---
icon: material/power-plug-outline
---

Initialize and shut down [pipeline units](https://doc.log10x.com/engine/pipeline/#units) using JavaScript.

## Unit Initialization

Unit `constructor()` methods run when a pipeline unit starts, allowing for resource initialization, logging, and configuration.

``` js
// @loader: tenx

import {TenXUnit, TenXEnv, TenXConsole} from '@tenx/tenx'

export class SymbolLoaderUnit extends TenXUnit {

    static shouldLoad(config) {
       return !TenXEnv.get("quiet") && (config.unitName == "symbolLoader");
    }

    constructor() {
        TenXConsole.log("Loading symbol libraries from: " + this.symbolPaths);
    }
}
```

## Unit Shutdown

A unit's `close()` method runs when the unit stops. See [unit shutdown](https://doc.log10x.com/run/transform/script/unitShutdown/).
