# Per-route User-Agent host bundle for DSH

[中文](README.md)

This bundle lets DSH `llm-pi-ai` routes use their saved `headers.User-Agent` and adds the read-only `providerUserAgent/describe` endpoint. The default still comes from the running engine's `attributionHeaders()`, including `DSH_USER_AGENT_SUFFIX`. Inference, network model discovery, and the query all use one resolver, so the value shown by the client matches outgoing requests.

Compatibility is pinned to DSH / `@deepseek-ai/dsh-llm-pi-ai` **0.2.2-rc.5**, `@earendil-works/pi-ai` **1.7.0**, and Node **24.9.0+**. Before upgrading, review the upstream source, version constraints, and all three replacement locations, then rebuild. This bundle does not guess how to patch other versions.

## Behavior

- Configuration stays in `llm-pi-ai.providers.<route>.headers`. There is no second configuration store or credential storage.
- Header names are case-insensitive. If one object contains multiple UA aliases with different casing, the last entry wins, matching the original adapter's `Headers.set` order.
- Removing the field restores the engine default. An explicit empty string sends an empty UA. Fetch normalization removes surrounding whitespace, so an all-whitespace value also becomes empty.
- The query reads only the selected route's UA and returns its normalized value. It returns no other headers, keys, or cookies and performs no provider network request or credential lookup.
- The existing request-header waterfall still runs. The saved route UA has final priority when attribution is merged; other attribution fields still come from the engine.
- The policy covers only the pi-ai routes managed by this bundle. Other adapters such as `llm-deepseek` and existing session content do not pass through it. Model discovery uses draft headers when provided, otherwise the saved route headers, then the engine default UA.

## Build and local validation

Install development dependencies in this directory and select the DSH installation to support:

```sh
npm install --ignore-scripts
export DSH_INSTALL_DIR=/absolute/path/to/dsh
npm test
npm run build
npm pack --ignore-scripts
```

You can also run `node build.mjs --host /absolute/path/to/dsh`. `npm test` first builds `.test/host.mjs`, then runs Node tests. That artifact resolves shared dependencies against the selected host for testing only and is excluded from the package. Tests connect only to `127.0.0.1` with synthetic credentials. They exercise the real HTTP inference and model-discovery paths for all three SDK protocols. The capture server returns a fixed terminal 400 for inference to verify outgoing requests without fabricating three successful completion streams. Tests also cover parallel route isolation, live configuration on subsequent calls, casing, empty values, clearing, query boundaries, Gateway invocation and disposal, and upstream source drift.

`npm pack --ignore-scripts` requires the build to have completed first. Install the prebuilt tarball so the host profile does not need to run installation scripts. Testing and building do not load a live profile, restart DSH, or write to its global installation.

## Install in a user profile

Install the built tarball as a local bundle in the intended profile, for example:

```sh
dsh plugin --profile <profile> add /absolute/path/to/dsh-go-provider-user-agent-host-0.1.0.tgz
```

The composition patch replaces the module of the existing `id: llm-pi-ai` row with this bundle. It preserves the id, settings namespace, and original complete `apply` registration logic. It does not register a second adapter competing for the same routes. Inspect `dsh --profile <profile> --dump-config` and confirm that the row's effective `name` is `@dsh-go/provider-user-agent-host`. Later profile, home, and CLI patches can still override that row.

The change takes effect after reloading through the normal DSH profile lifecycle. Building a tarball does not change a running process. Removing this bundle and reloading restores the upstream module. Installation, activation, and reload are actions for the host operator; this repository does not perform them automatically.

## Read-only endpoint

Use an authenticated DSH Gateway / Remote connection, as for the existing settings endpoints:

```text
providerUserAgent/describe {}
providerUserAgent/describe {"provider":"my-gateway"}
```

Omitting `provider` returns the engine default. A supplied value must name a configured route owned by this adapter:

```json
{
  "supported": true,
  "provider": "my-gateway",
  "effectiveUserAgent": "custom-client/1",
  "configuredUserAgent": "custom-client/1"
}
```

The response omits `configuredUserAgent` when no UA is configured and retains `""` for an explicit empty UA. An unknown route or a route owned by another adapter fails with `provider-user-agent/provider-unavailable`. The endpoint uses the public Typert host registry, strict named parameters, and standard Gateway access checks. It adds no anonymous HTTP route.

For older hosts lacking this endpoint, the client treats `gateway/invocation-unavailable` and `gateway/method-unavailable` as unsupported UA editing. On rc.5 the former means no Remote definition exports the endpoint; the latter means an active service lacks the method. `gateway/definition-unavailable`, `gateway/service-unavailable`, network errors, and timeouts indicate a loading or connection failure and should remain retryable instead of being reported as unsupported.

## Model discovery before saving

The bundle also registers `llm/discoverModelsWithHeaders` so the mobile client can discover models using the current route draft. It retains the original `settingsNs` and `request` parameters; `request.headers` is a required array of `{name, value}` entries. An empty array clears saved headers for this probe. When headers are omitted, the client calls the original `llm/discoverModels` and retains saved configuration. Draft headers apply only to this request and are never persisted. Duplicate or invalid entries fail explicitly; the client does not discard headers and retry.

The endpoint belongs to a separate plugin service and retains the original LLM catalog, lazy credential resolution, error handling, and cancellation. A typed API key takes priority over a saved credential. If the host lacks the endpoint, the client keeps the failure instead of silently sending another request with different headers.

## Controlled source extension

The upstream `llm-pi-ai/request-headers` waterfall runs before engine attribution is enforced, so it cannot implement a custom UA. This bundle reuses the upstream source through its explicit `./src/*` export at build time and replaces three explicit locations in memory as esbuild loads these two files:

- `adapter.ts`: attribution merging after the request-header waterfall.
- `discovery.ts`: draft-header selection and attribution merging for model-list requests.

Both request paths call one local resolver. The original `Config`, `name`, `inject`, and complete `apply` remain in use. A version mismatch or a missing or repeated replacement location fails the build explicitly. The bundle changes no global `fetch`, process-wide identity, or installed source file. This is a controlled extension for a fixed version, not an existing upstream UA override API.

Repository code is AGPL-3.0-only. The bundled upstream DSH code retains its MIT license; see [third-party notices](THIRD_PARTY_NOTICES.md).
