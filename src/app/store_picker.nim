## The searchable model picker's data (owner direction 8 Dec 2026: "not dropdown ... more like a pop-up and or
## searchable table, because of the many model, with like add button on the like top right, close button etc").
##
## Pure functions over the catalog's ``store_index`` rows, so the dialog only renders: what each row says, which rows
## a query matches, and in what order (what loads first, then by name).

import std/[algorithm, json, strutils]

type
  StoreEntry* = object
    name*, kind*, base*, group*, reason*, sharedWith*: string
    version*: int
    bytes*: int64
    loadable*: bool

proc text(node: JsonNode, key: string): string =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString: node[key].getStr else: ""

proc storeEntries*(catalog: JsonNode): seq[StoreEntry] =
  ## Every row of the store index. An older server sends only the whole models it can load (``store_models``):
  ## those are listed as models that load.
  if catalog.kind != JObject: return
  if not catalog.hasKey("store_index") or catalog["store_index"].kind != JArray:
    if catalog.hasKey("store_models") and catalog["store_models"].kind == JArray:
      for row in catalog["store_models"]:
        let name = text(row, "name")
        if name.len > 0:
          result.add StoreEntry(name: name, kind: "model", loadable: true,
            version: (if row.hasKey("version") and row["version"].kind == JInt: row["version"].getInt else: 0))
    return
  for row in catalog["store_index"]:
    let name = text(row, "name")
    if name.len == 0: continue
    result.add StoreEntry(
      name: name, kind: text(row, "kind"), base: text(row, "base"), group: text(row, "group"),
      reason: text(row, "reason"), sharedWith: text(row, "shared_with"),
      version: (if row.hasKey("version") and row["version"].kind == JInt: row["version"].getInt else: 0),
      bytes: (if row.hasKey("bytes") and row["bytes"].kind == JInt: row["bytes"].getBiggestInt.int64 else: 0'i64),
      loadable: row.hasKey("loadable") and row["loadable"].kind == JBool and row["loadable"].getBool)

proc storeIndexOffered*(catalog: JsonNode): bool =
  ## Whether the server sends the full store index, and with it the one-step store assignment per specialist
  ## (``assign_role`` with ``store_model``). An older server sends neither.
  catalog.kind == JObject and catalog.hasKey("store_index") and catalog["store_index"].kind == JArray

proc kindLabel*(entry: StoreEntry): string =
  case entry.kind
  of "model": "Model"
  of "adapter": "Adapter"
  else: "Other"

proc sizeLabel*(bytes: int64): string =
  ## Binary units, one decimal (the store's sizes: 0.04 GiB adapters to 7.2 GiB models).
  if bytes <= 0: return "—"
  const units = ["B", "KiB", "MiB", "GiB", "TiB"]
  var value = bytes.float
  var unit = 0
  while value >= 1024.0 and unit < units.high:
    value /= 1024.0
    inc unit
  if unit == 0: $bytes & " B" else: formatFloat(value, ffDecimal, 1) & " " & units[unit]

proc reasonLabel*(entry: StoreEntry): string =
  ## Why a row cannot be chosen, in the owner's words; "" when it can.
  if entry.loadable: return ""
  case entry.reason
  of "family_not_supported": "This server cannot load this model family yet"
  of "base_not_loadable": "Its base model cannot be loaded here yet"
  of "base_not_in_store": "Its base model is not in the store"
  of "not_a_model": "Not a model (a training folder or a probe)"
  else: "Cannot be loaded here"

proc detailLabel*(entry: StoreEntry): string =
  ## The second line of a row: what it is built on and how it loads.
  if entry.kind == "adapter" and entry.base.len > 0:
    result = "Adapter on " & entry.base
  elif entry.kind == "model":
    result = "Whole model"
  if entry.loadable and entry.sharedWith.len > 0:
    result.add (if result.len > 0: " · " else: "") & "shares the loaded " & entry.sharedWith
  if not entry.loadable:
    result.add (if result.len > 0: " · " else: "") & reasonLabel(entry)

proc matches*(entry: StoreEntry, query: string): bool =
  ## Every word of the query appears in the name, the base, the kind or the group (any case, any order).
  let haystack = (entry.name & " " & entry.base & " " & kindLabel(entry) & " " & entry.group).toLowerAscii
  for word in query.toLowerAscii.splitWhitespace:
    if word notin haystack: return false
  true

proc storeRows*(entries: seq[StoreEntry], query: string, kinds: openArray[string] = [],
                loadableOnly = false): seq[StoreEntry] =
  ## The rows to show: those matching the query (and kind filter), what loads first, then by name.
  for entry in entries:
    if kinds.len > 0 and entry.kind notin kinds: continue
    if loadableOnly and not entry.loadable: continue
    if entry.matches(query): result.add entry
  result.sort(proc(a, b: StoreEntry): int =
    result = cmp(b.loadable, a.loadable)
    if result == 0: result = cmp(a.kind != "model", b.kind != "model")
    if result == 0: result = cmp(a.name.toLowerAscii, b.name.toLowerAscii))

proc findEntry*(entries: seq[StoreEntry], name: string): int =
  ## The index of the named row, or -1.
  for index, entry in entries:
    if entry.name == name: return index
  -1
