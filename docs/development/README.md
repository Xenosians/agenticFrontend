# Developing Janus: the frontend (Nim/Karax)

This guide is for people who continue Janus's browser app (`agenticFrontend`). The app is written in Nim, compiled
to one JavaScript bundle (`public/js/app.js`) and rendered with Karax. It talks only to the Phoenix backend.
Companion guides:

- AI service: `agenticaiPersonal/itsm-agent/docs/development/README.md`
- Backend: `agenticBackend/itsm_backend/docs/development/README.md`

## Contents

1. [Set up and run](#1-set-up-and-run)
2. [Where things live](#2-where-things-live)
3. [Rules every view follows](#3-rules-every-view-follows)
4. [Walkthrough: a view backed by an API](#4-walkthrough-a-view-backed-by-an-api)
5. [Testing](#5-testing)
6. [Design system](#6-design-system)
7. [Conventions and pitfalls](#7-conventions-and-pitfalls)

## 1. Set up and run

```bash
nimble install -d
nimble build                      # compiles src/ into public/js/app.js and stamps asset URLs
python -m http.server 8080 -d public
```

`public/config.js` points the app at the backend (`backendBaseUrl`). Phoenix must allow the frontend's origin.
`public/js/app.js` is generated and committed: rebuild it whenever you change Nim source, and commit it with the
source. Never edit it by hand.

## 2. Where things live

| Path | What it holds |
| --- | --- |
| `src/agenticFrontend.nim` | The app shell: header, view switching, command palette, shortcuts |
| `src/components/<view>.nim` | Markup for one view or panel (`chat.nim`, `engineering.nim`, `workflows.nim`, ...) |
| `src/app/<topic>.nim` | Logic without markup: parsing server answers, drafts, validation |
| `src/app/<topic>_bridge.nim` | Calls the API, updates `AppState`, redraws |
| `src/app/types.nim`, `src/app/state.nim` | The single `AppState` and its defaults |
| `src/api/<resource>.nim` | HTTP calls to the backend, one file per resource |
| `public/css/` | Theme tokens in `app.css`, then `polish.css`, `desktop-ui.css`, `workspace.css` |
| `tests/test_*.nim` | Logic tests, run with Node |
| `tests/test_*.py` | Browser tests (Playwright) against the built bundle, with fixtures |

## 3. Rules every view follows

1. **The server is the truth.** Parse every answer strictly in `src/app/` and refuse what the view could not show
   correctly (a repeated id, a wrong version). A parse failure shows an error, never half a view.
2. **Never trust a late answer.** Each request carries a token from `begin...Request`; an answer for an older
   request (another view, another owner after sign-out) is dropped.
3. **Every change sends CSRF** (`X-CSRF-Token`) and `credentials: include`.
4. **Plain words.** Visible text says what people need, in their words: no framework, server or internal guard
   names; one sentence of explanation at most. `tests/test_plain_language.py` enforces it.
5. **No inline styles.** The production CSP forbids `style` attributes; key per-item visuals to `data-*`
   attributes in the stylesheet, or set custom properties from script.

## 4. Walkthrough: a view backed by an API

The model to copy is the **Topology & PCB** dashboard: an API client, a strict parser, a bridge and a component.
Each layer has one job.

### 4.1 The API client (`src/api/engineering.nim`)

One small `send` per resource: JSON in and out, CSRF on changes, cookies always, and a readable error built from
the backend's stable error code.

```nim
proc topologyPath(id = "", suffix = ""): string =
  result = frontendConfig.backendBaseUrl & "/api/v1/topologies"
  if id.len > 0: result &= "/" & encodeUrl(id, usePlus = false)
  result &= suffix

proc send(url: string, verb: HttpMethod, csrf = "", payload: JsonNode = nil): Future[JsonNode] {.async.} =
  let headers = newHeaders()
  if payload != nil: headers["Content-Type"] = "application/json"
  if csrf.len > 0: headers["X-CSRF-Token"] = csrf
  let options = if payload == nil:
      newFetchOptions(metod = verb, credentials = fcInclude, mode = fmCors, headers = headers)
    else:
      newFetchOptions(metod = verb, credentials = fcInclude, mode = fmCors, headers = headers,
                      body = cstring($payload))
  let response = await sendRequest(url, options)
  if not response.ok: raise newException(ValueError, engineeringError(response.status, response.body))
  return decodeJson(response.body)

proc listTopologies*(): Future[JsonNode] = send(topologyPath(), HttpGet)
```

### 4.2 The parser (`src/app/engineering.nim`)

Parse strictly; fail with a sentence the person can act on.

```nim
proc parseTopologyList*(data: JsonNode): seq[TopologySummary] =
  var identities: seq[string]
  for row in requireArray(data, "topologies"):
    let id = requireHex(row, "topology_id", 32)
    if id in identities: fail("The topology list repeats an identity.")
    identities.add id
    result.add TopologySummary(id: id, name: checkedName(row), version: requireInt(row, "version"),
      digest: requireHex(row, "design_sha256", 64), updatedAt: text(row, "updated_at"))
```

### 4.3 The bridge (`src/app/engineering_bridge.nim`)

The bridge owns the request lifecycle: busy flag, error, and the request token that drops late answers.

```nim
proc refreshTopologies*(state: AppState) {.async.} =
  if not state.auth.authenticated or engineeringBusy(state): return
  let request = beginEngineeringRequest(state)
  state.engineeringBusy = true
  state.engineeringError = ""
  redraw(kxi)
  try:
    let rows = parseTopologyList(await engineeringApi.listTopologies())
    if not matchesEngineeringRequest(state, request): return     # a late answer: drop it
    state.engineeringTopologies = rows
    state.engineeringLoaded = true
  except CatchableError as exc:
    if matchesEngineeringRequest(state, request): state.engineeringError = exc.msg
  finally:
    if matchesEngineeringRequest(state, request): state.engineeringBusy = false
    redraw(kxi)
```

`beginEngineeringRequest` (in `src/app/request_context.nim`) records the signed-in account and bumps an epoch;
`matchesEngineeringRequest` is true only for the newest request of the same account.

### 4.4 The component (`src/components/engineering.nim`)

Markup only: read `state`, call bridge procedures from handlers.

```nim
proc renderEngineeringPanel*(state: AppState): VNode =
  result = buildHtml(section(class = "conversation")):
    tdiv(class = "workspace-panel topology-panel"):
      tdiv(class = "workspace-panel-heading"):
        tdiv(class = "workspace-panel-copy"):
          strong: text "Infrastructure topology and PCB"
          small: text "Desired designs, observed state and read-only comparisons"
      ...
```

A handler created inside a Karax `for` loop shares the loop variable in JavaScript: render each item through its
own proc so each handler captures its own item.

## 5. Testing

**Logic tests (Nim, run with Node)** cover parsers and drafts:

```nim
import std/[json, strutils, unittest]
import ../src/app/engineering

suite "topology design":
  test "a saved topology round-trips through the editor model":
    let draft = parseTopology(savedJson())
    check draft.nodes.len == 2 and draft.edges.len == 1
    let payload = topologySavePayload(draft)
    check payload["design"] == savedJson()["topology"]["design"]
    check payload["base_version"].getInt == 1
```

```bash
nim js -o:.runtime/test_engineering.js -r tests/test_engineering.nim
```

**Browser tests (Python + Playwright)** serve the built bundle on a loopback port, answer every `/api/` call from
fixtures, and check what a person sees and what the app sends:

```python
def test_a_new_topology_is_drawn_typed_and_saved_with_csrf(self):
    self.open_first_chat()
    self.open_engineering()
    self.page.locator("#topologyNodeKind").select_option("container")
    self.page.locator("#topologyNodeName").fill("itsm-surrealdb")
    self.page.get_by_role("button", name="Add node", exact=True).click()
    ...
    self.page.get_by_role("button", name="Save", exact=True).click()
    expect(self.page.get_by_text("Saved version 1.", exact=True)).to_be_visible()
    self.assertEqual(self.saves[0]["csrf"], "fixture-csrf")
```

```bash
nimble build && python tests/test_engineering.py
```

They run under the production CSP and never touch real accounts or providers. To prove a new browser test is not
vacuous, run it against the previous build first: it must fail there.

## 6. Design system

- Colours, sizes and spacing come from tokens (`public/css/theme.css`, `design.css`, `app.css`): `--text`,
  `--text-soft`, `--border`, `--text-sm`, `--control-h`, ... Never hard-code a colour.
- Type scale 12/13/15/16/18/22 (13 px body), controls 32 px (28 px small). `tests/test_design_system.py` pins it.
- Icons are Lucide; the font is Inter. Text must reach 4.5:1 contrast; browser tests measure it.
- A new stylesheet needs its `<link>` in `public/index.html` and an entry in `scripts/stamp_assets.nims`.

## 7. Conventions and pitfalls

- Put parsing and rules in `src/app/` with a Nim test; keep components thin.
- The app redraws often (every second and on each keystroke): anything called from render must be cheap and must
  return without work when nothing changed.
- A CSS `::before` glyph becomes part of a control's accessible name; give decorative content empty alt text
  (`content: "✓\00a0" / "";`).
- Some source files have mixed line endings; keep the ending of the block you edit.
- Keep `docs/` for product documentation; agent notes and local audits stay outside the repository.
