## The Tasks list (Jira tickets) and the IT assets inventory (owner decisions 4 Dec 2026): what the browser reads
## from Phoenix's overviews, and the one sentence shown when a read fails.
import std/[json, strutils, unittest]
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

suite "work plan":
  # Owner decision 4 Dec 2026: "Janus shows the plan and the exact request it will run; a 'Do it' button sends
  # that request (editable first), then the usual approvals".
  test "a plan keeps the ticket, the one-line plan and the request":
    let body = %*{"ok": true, "schema": "ticket-work-plan.v1", "comments_read": true, "comment_count": 2,
      "ticket": {"key": "SUP-24", "summary": "User needs 5 new email addresses", "status": "Open"},
      "plan": "Create the five mailboxes, then comment the addresses on SUP-24.",
      "request": "Create five mailboxes for SUP-24, then comment the result on SUP-24.", "drafted_by": "model"}
    let plan = parseWorkPlan(body)
    check plan.key == "SUP-24"
    check plan.summary == "User needs 5 new email addresses"
    check plan.plan.startsWith("Create the five mailboxes")
    check plan.request == "Create five mailboxes for SUP-24, then comment the result on SUP-24."
    check plan.commentCount == 2 and plan.commentsRead
    check not plan.fixed

  test "without a usable draft the request is empty, for the owner to write":
    let plan = parseWorkPlan(%*{"schema": "ticket-work-plan.v1", "ticket": {"key": "SUP-24", "summary": "s"},
      "plan": "Janus could not draft a plan for SUP-24. Write what Janus should do below.", "request": "",
      "drafted_by": "janus", "comments_read": false})
    check plan.fixed and not plan.commentsRead and plan.request == ""

  test "a plan without a ticket key, or a model draft without a request, is refused, never shown":
    expect ValueError:
      discard parseWorkPlan(%*{"schema": "ticket-work-plan.v1", "ticket": {"summary": "s"}, "plan": "p",
                               "request": "r"})
    expect ValueError:
      discard parseWorkPlan(%*{"schema": "ticket-work-plan.v1", "ticket": {"key": "SUP-1"}, "plan": "p",
                               "drafted_by": "model"})
    expect ValueError:
      discard parseWorkPlan(%*{"schema": "tickets-overview.v1"})

  test "each refusal the server names is one plain sentence":
    check workPlanFailure("ticket_not_found") == "That ticket was not found in Jira."
    check workPlanFailure("tickets_read_failed") == "Jira could not be read just now. Try again in a moment."
    check workPlanFailure("tickets_not_configured") ==
      "Jira is not connected to this Janus. Ask the operator to set it up."
    check workPlanFailure("anything else") == "Janus could not prepare a plan just now. Try again in a moment."
