import std/[json, unittest]
import ../src/app/store_picker

let catalog = %*{"store_index": [
  {"name": "Qwen3-0.6B", "kind": "model", "version": 2, "bytes": 1513975296, "base": nil, "group": "",
   "loadable": true, "reason": nil, "shared_with": "qwen3-0.6b"},
  {"name": "runs/proxmox/proxmox-20261207T135140Z", "kind": "adapter", "version": 1, "bytes": 96468992,
   "base": "Ministral-3-3B-Instruct-2512-BF16", "group": "runs", "loadable": true, "reason": nil,
   "shared_with": "hub-main"},
  {"name": "runs/access/access-1", "kind": "adapter", "version": 1, "bytes": 42000000, "base": nil,
   "group": "runs", "loadable": false, "reason": "base_not_in_store", "shared_with": nil},
  {"name": "probes/fedora-live", "kind": "other", "version": 1, "bytes": 12, "base": nil, "group": "probes",
   "loadable": false, "reason": "not_a_model", "shared_with": nil},
  {"name": "", "kind": "model"}]}

suite "store picker rows":
  test "every named row of the store index is read; an older catalog has none":
    let entries = storeEntries(catalog)
    check entries.len == 4
    check entries[0].version == 2 and entries[0].loadable and entries[0].sharedWith == "qwen3-0.6b"
    check storeEntries(newJNull()).len == 0
    # An older server lists only the whole models it can load, and offers no one-step store assignment.
    let olderCatalog = %*{"store_models": [{"name": "Fixture-0.6B", "version": 3}, {"name": ""}]}
    let older = storeEntries(olderCatalog)
    check older.len == 1 and older[0].kind == "model" and older[0].loadable and older[0].version == 3
    check not storeIndexOffered(olderCatalog) and storeIndexOffered(catalog)

  test "a query matches every word in the name, base, kind or group, in any case and order":
    let entries = storeEntries(catalog)
    check storeRows(entries, "").len == 4
    check storeRows(entries, "PROXMOX ministral").len == 1
    check storeRows(entries, "adapter").len == 2
    check storeRows(entries, "ministral access").len == 0

  test "what loads comes first, whole models before adapters, then by name":
    let rows = storeRows(storeEntries(catalog), "")
    check rows[0].name == "Qwen3-0.6B"
    check rows[1].name == "runs/proxmox/proxmox-20261207T135140Z"
    check not rows[2].loadable and not rows[3].loadable

  test "kind and loadable filters":
    let entries = storeEntries(catalog)
    check storeRows(entries, "", ["model"]).len == 1
    check storeRows(entries, "", loadableOnly = true).len == 2

  test "labels say what a row is and why it cannot be chosen":
    let entries = storeEntries(catalog)
    check sizeLabel(1513975296) == "1.4 GiB"
    check sizeLabel(96468992) == "92.0 MiB"
    check sizeLabel(0) == "—"
    check detailLabel(entries[0]) == "Whole model · shares the loaded qwen3-0.6b"
    check detailLabel(entries[1]) == "Adapter on Ministral-3-3B-Instruct-2512-BF16 · shares the loaded hub-main"
    check detailLabel(entries[2]) == "Its base model is not in the store"
    check reasonLabel(entries[3]) == "Not a model (a training folder or a probe)"
    check findEntry(entries, "probes/fedora-live") == 3 and findEntry(entries, "missing") == -1
