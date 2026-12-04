## The Tasks list (Jira tickets) and the IT assets inventory (owner decisions 4 Dec 2026): what the browser reads
## from Phoenix's overviews, and the one sentence shown when a read fails.
import std/[json, unittest]
import ../src/api/work_overview

suite "ticket queue":
  test "tickets are read in the AI's order with their visible fields":
    let body = %*{"ok": true, "schema": "tickets-overview.v1", "count": 2, "truncated": false, "tickets": [
      {"provider": "jira", "key": "SUP-26", "summary": "Matrix request", "status": "Waiting for support",
       "ticket_type": "[System] Service request", "priority": "Medium", "assignee": nil, "reporter": "r",
       "project_key": "SUP", "project_name": "Support", "created_at": "2026-11-05T05:36:28.765+0700",
       "updated_at": nil},
      {"provider": "jira", "key": "SUP-25", "summary": "Matrix check", "status": "Pending",
       "ticket_type": "Task", "priority": "Highest", "assignee": "Alifio Y.A.S", "project_key": "SUP"}]}
    let queue = parseTicketQueue(body)
    check queue.tickets.len == 2
    check queue.tickets[0].key == "SUP-26"
    check queue.tickets[0].assignee == ""
    check queue.tickets[0].created == "2026-11-05"
    check queue.tickets[1].assignee == "Alifio Y.A.S"
    check queue.tickets[1].priority == "Highest"
    check not queue.truncated

  test "a row without a key or summary is dropped, never invented":
    let body = %*{"schema": "tickets-overview.v1", "tickets": [{"summary": "no key"}, {"key": "SUP-1"},
      {"key": "SUP-2", "summary": "ok", "status": "Open"}]}
    check parseTicketQueue(body).tickets.len == 1

  test "another schema is refused":
    expect ValueError:
      discard parseTicketQueue(%*{"schema": "something-else", "tickets": []})

  test "queue filters become query text with only the known names":
    check ticketQueueQuery("", "") == ""
    check ticketQueueQuery("Pending", "") == "?status=Pending"
    check ticketQueueQuery("In Progress", "sup") == "?status=In%20Progress&project=sup"

suite "IT asset inventory":
  test "assets are read with owner and status":
    let body = %*{"ok": true, "schema": "assets-overview.v1", "count": 1, "truncated": true, "assets": [
      {"provider": "sqlite", "asset_id": "LAPTOP-001", "name": "Laptop 1", "asset_type": "laptop",
       "status": "in_use", "owner_id": "jdoe", "serial_number": nil, "platform": "Windows", "location": nil}]}
    let inventory = parseAssetInventory(body)
    check inventory.assets.len == 1
    check inventory.assets[0].owner == "jdoe"
    check inventory.assets[0].location == ""
    check inventory.truncated

  test "asset filters become query text":
    check assetInventoryQuery("", "") == ""
    check assetInventoryQuery("lap top", "in_use") == "?text=lap%20top&status=in_use"

suite "read failures":
  test "each named failure has one plain sentence":
    check overviewFailure("tickets_not_configured").len > 0
    check overviewFailure("tickets_not_configured") != overviewFailure("tickets_read_failed")
    check overviewFailure("assets_not_configured").len > 0
    check overviewFailure("<script>") == overviewFailure("tickets_unavailable")

suite "asset labels":
  test "stored statuses read as words; empty cells show a dash":
    check assetStatusLabel("in_use") == "In use"
    check assetStatusLabel("repair") == "In repair"
    check assetStatusLabel("on_loan") == "On loan"
    check assetStatusLabel("") == "—"
    check shownOrDash("  ") == "—"
    check shownOrDash("HQ") == "HQ"
