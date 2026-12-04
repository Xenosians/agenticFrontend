## The Tasks list and the IT assets inventory (owner decisions 4 Dec 2026), read from Phoenix:
##   GET /api/v1/tickets/overview?status=&project=   -> tickets-overview.v1
##   GET /api/v1/assets/overview?text=&status=       -> assets-overview.v1
## Both are read-only. Parsing keeps only the visible fields; a row without its identity is dropped.
import std/[json, strutils, uri]

type
  TicketRow* = object
    key*, summary*, status*, kind*, priority*, assignee*, project*, created*: string

  TicketQueue* = object
    tickets*: seq[TicketRow]
    truncated*: bool

  AssetRow* = object
    id*, name*, kind*, status*, owner*, platform*, location*: string

  AssetInventory* = object
    assets*: seq[AssetRow]
    truncated*: bool

proc field(row: JsonNode, key: string): string =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JString: row[key].getStr.strip() else: ""

proc flag(body: JsonNode, key: string): bool =
  body.kind == JObject and body.hasKey(key) and body[key].kind == JBool and body[key].getBool

proc rows(body: JsonNode, schema, key: string): seq[JsonNode] =
  if body.kind != JObject or field(body, "schema") != schema:
    raise newException(ValueError, "The server answered with an unexpected overview.")
  if body.hasKey(key) and body[key].kind == JArray:
    for row in body[key]: result.add(row)

proc parseTicketQueue*(body: JsonNode): TicketQueue =
  for row in rows(body, "tickets-overview.v1", "tickets"):
    let key = field(row, "key")
    let summary = field(row, "summary")
    if key.len == 0 or summary.len == 0: continue
    let created = field(row, "created_at")
    result.tickets.add(TicketRow(key: key, summary: summary, status: field(row, "status"),
      kind: field(row, "ticket_type"), priority: field(row, "priority"), assignee: field(row, "assignee"),
      project: field(row, "project_key"), created: (if created.len >= 10: created[0 ..< 10] else: created)))
  result.truncated = flag(body, "truncated")

proc parseAssetInventory*(body: JsonNode): AssetInventory =
  for row in rows(body, "assets-overview.v1", "assets"):
    let id = field(row, "asset_id")
    let name = field(row, "name")
    if id.len == 0 or name.len == 0: continue
    result.assets.add(AssetRow(id: id, name: name, kind: field(row, "asset_type"), status: field(row, "status"),
      owner: field(row, "owner_id"), platform: field(row, "platform"), location: field(row, "location")))
  result.truncated = flag(body, "truncated")

proc query(pairs: openArray[(string, string)]): string =
  var parts: seq[string]
  for (name, value) in pairs:
    if value.strip().len > 0:
      parts.add(name & "=" & encodeUrl(value.strip(), usePlus = false))
  if parts.len > 0: "?" & parts.join("&") else: ""

proc ticketQueueQuery*(status, project: string): string =
  query([("status", status), ("project", project)])

proc assetInventoryQuery*(text, status: string): string =
  query([("text", text), ("status", status)])

proc overviewFailure*(code: string): string =
  ## One plain sentence per failure the server names; anything else is "unavailable".
  case code
  of "tickets_not_configured": "Jira is not connected to this Janus. Ask the operator to set it up."
  of "tickets_read_failed": "Jira could not be read just now. Try again in a moment."
  of "tickets_filter_invalid", "filter_invalid": "That filter is not valid. A project is its Jira key, like SUP."
  of "assets_not_configured": "No asset inventory is connected to this Janus."
  of "assets_read_failed": "The asset inventory could not be read just now. Try again in a moment."
  of "assets_unavailable": "The asset inventory is not available right now."
  else: "The ticket list is not available right now."

proc assetStatusLabel*(status: string): string =
  ## The inventory's stored status as a person reads it; an unknown one is shown as stored, capitalised.
  case status
  of "in_use": "In use"
  of "available": "Available"
  of "repair": "In repair"
  of "retired": "Retired"
  of "": "—"
  else: (status[0].toUpperAscii & status[1 .. ^1]).replace('_', ' ')

proc shownOrDash*(value: string): string =
  if value.strip().len == 0: "—" else: value
