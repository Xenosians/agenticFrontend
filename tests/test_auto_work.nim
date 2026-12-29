import std/[json, strutils, unittest]
import ../src/app/auto_work

# The queue as the AI sends it through Phoenix (services/ticket_queue.py status()).
let answer = %*{
  "schema": "janus-ticket-queue.v1",
  "owner_configured": true, "enabled": true, "auto_complete": true, "paused": false, "running": true,
  "max_attempts": 3, "retry_delay_seconds": 30, "done_status": "Done", "counts": {"queued": 1},
  "entries": [
    {"id": "0123456789ab", "ticket_key": "SUP-41", "summary": "VM 105 is down", "state": "completed",
     "source": "label", "attempts": 1, "max_attempts": 3, "result_commented": true, "auto_completed": true,
     "completion_note": "auto_complete", "last_error": nil, "updated_at": "2026-12-16T08:00:00Z",
     "evidence": ["proxmox_guest_start: Started VM 105.", 42]},
    {"id": "abcdefabcdef", "ticket_key": "SUP-42", "state": "needs_owner", "source": "owner",
     "last_error": "no_change_made", "attempts": 1, "max_attempts": 3},
    {"id": "fedcba987654", "ticket_key": "SUP-44", "state": "awaiting_approval", "source": "label",
     "chat_id": "0123456789abcdef0123456789abcdef", "attempts": 1, "max_attempts": 3},
    {"id": "", "ticket_key": "SUP-43"},
    "not a row"]}

suite "ticket auto-work queue":
  test "the queue's switches and rows are read; rows in an unknown shape are left out":
    let panel = parseAutoWork(answer)
    check panel.loaded and panel.enabled and panel.autoComplete and panel.running and not panel.paused
    check panel.maxAttempts == 3 and panel.doneStatus == "Done"
    check panel.entries.len == 3
    check panel.entries[0].ticketKey == "SUP-41" and panel.entries[0].resultCommented
    check panel.entries[0].evidence == @["proxmox_guest_start: Started VM 105."]
    check panel.entries[1].lastError == "no_change_made"

  test "an entry's own chat is kept only when it is a chat id":
    let panel = parseAutoWork(answer)
    check panel.entries[2].chatId == "0123456789abcdef0123456789abcdef"
    check panel.entries[0].chatId == "" and panel.entries[1].chatId == ""
    for odd in [%*"../chats", %*"0123456789ABCDEF0123456789ABCDEF", %*"0123", %*42]:
      let row = %*{"schema": "janus-ticket-queue.v1", "entries": [{"id": "0123456789ab", "ticket_key": "SUP-45",
                                                                    "state": "awaiting_approval"}]}
      row["entries"][0]["chat_id"] = odd
      check parseAutoWork(row).entries[0].chatId == ""

  test "the chat opens from an entry only while it waits for the owner and has its chat":
    let panel = parseAutoWork(answer)
    check canOpenChat(panel.entries[2])
    check not canOpenChat(panel.entries[0]) and not canOpenChat(panel.entries[1])
    check not canOpenChat(AutoWorkEntry(state: "awaiting_approval"))
    check canOpenChat(AutoWorkEntry(state: "needs_owner", chatId: "0123456789abcdef0123456789abcdef"))
    check not canOpenChat(AutoWorkEntry(state: "completed", chatId: "0123456789abcdef0123456789abcdef"))

  test "an answer without the queue's schema is refused, not shown as an empty queue":
    expect ValueError: discard parseAutoWork(%*{"enabled": true, "entries": []})
    expect ValueError: discard parseAutoWork(newJArray())
    expect ValueError: discard parseAutoWork(nil)

  test "states and reasons read as plain words":
    check stateLabel("needs_owner") == "Needs you"
    check stateLabel("awaiting_approval") == "Waiting for your approval"
    check stateLabel("something_new") == "Something new"
    check reasonLabel("no_change_made") == "Janus only read; the requested change did not happen."
    check reasonLabel("ticket_comment_outcome_unknown").startsWith("The outcome could not be confirmed")
    check reasonLabel("") == ""

  test "a refused change says why":
    # The AI sends one sentence for every failed completion, also when the outcome is unknown.
    let sentence = "The ticket could not be completed."
    check refusalLabel("ticket_completion_outcome_unknown", sentence) == reasonLabel("ticket_completion_outcome_unknown")
    check refusalLabel("ticket_transition_unavailable", sentence) == "The ticket cannot move to the done status."
    check refusalLabel("tickets_not_configured", sentence) == "Jira is not connected to this Janus."
    check refusalLabel("ticket_completion_failed", sentence) == sentence
    check refusalLabel("ticket_already_queued", "SUP-41 is already in the queue.") == "SUP-41 is already in the queue."
    check refusalLabel("entry_running", "") == "Entry running."

  test "each row offers only the actions its state allows":
    let panel = parseAutoWork(answer)
    check not canRetry(panel.entries[0]) and not canCancel(panel.entries[0]) and not canComplete(panel.entries[0])
    check canRetry(panel.entries[1]) and canCancel(panel.entries[1])
    let open = AutoWorkEntry(state: "completed", completionNote: "auto_complete_off")
    check canComplete(open)
    check sourceLabel("label") == "from its janus label" and sourceLabel("owner") == "added by you"
