# iOS native browser and system tools

The app retains the independent `mcp__browser__*` and `mcp__system__*` tools. Their authenticated transport lives in `runtime/ios/phone/{plugin,bridge}.mjs` for wire compatibility; Swift dispatches them through `IOSNativeToolsBridge` and `IOSNativeToolConsent`. The phone-control catalog, CoreDevice/XCTest runner and phone-action executors have been removed.

`embed-engine.sh` embeds only the two shared transport modules, plus the browser and system catalogs/actions. Incremental builds remove the old phone catalog and executors. Browser site approval, system-tool consent and bounded request/result ownership remain in place.

The C symbols retain the `dsh_ios_phone` name for this shared transport. `native-check.mjs` verifies the actual linked binding's one-shot generation handling. `registry-check.mjs` verifies every retained browser/system schema, the absence of phone registrations and an actual ToolRuntime/MCP adapter request/result. They require the native fixture built by `build-native-check.py`, compatible Node headers and the locked DSH dependencies.

Portable embedding checks use `python3 tooling/ios/test-guest-embedding.py -v`. Pixel pet policy/assets remain covered by `tooling/ios/pet-overlay-tests/`; they do not establish on-device PiP duration, energy use or UIKit behavior when no Apple SDK is available.
