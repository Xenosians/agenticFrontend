## The owner's ticket Auto-work queue (owner direction, 15 Dec 2026): the server's answer read into plain rows, and
## the words the panel shows. Pure: no network, no DOM (tests/test_auto_work.nim).
import std/[json, strutils]

type
  AutoWorkEntry* = object
    ## One ticket in the queue, newest last as the server sends them.
    id*, ticketKey*, summary*, state*, source*, lastError*, completionNote*, updatedAt*: string
    chatId*: string  ## The ticket's own auto-work chat (where its approval card waits), or "".
    attempts*, maxAttempts*: int
    resultCommented*, autoCompleted*: bool
    evidence*: seq[string]

  AutoWorkPanel* = object
    loaded*: bool
    ownerConfigured*, enabled*, autoComplete*, paused*, running*: bool
    maxAttempts*: int
    doneStatus*: string
    entries*: seq[AutoWorkEntry]

const autoWorkSchema* = "janus-ticket-queue.v1"

proc str(node: JsonNode, key: string): string =
  if node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JString: node[key].getStr
  else: ""

proc int0(node: JsonNode, key: string): int =
  if node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JInt: node[key].getInt
  else: 0

proc flag(node: JsonNode, key: string): bool =
  node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JBool and node[key].getBool

proc chatIdOf(row: JsonNode): string =
  ## Phoenix's chat ids are 32 lowercase hex characters; anything else is never used to open a chat.
  let value = str(row, "chat_id")
  if value.len == 32 and value.allCharsInSet({'0'..'9', 'a'..'f'}): value else: ""

proc parseAutoWork*(data: JsonNode): AutoWorkPanel =
  ## An answer without the queue's schema is an error; rows in an unknown shape are left out.
  if data == nil or data.kind != JObject or str(data, "schema") != autoWorkSchema:
    raise newException(ValueError, "The auto-work answer is unreadable.")
  result.loaded = true
  result.ownerConfigured = flag(data, "owner_configured")
  result.enabled = flag(data, "enabled")
  result.autoComplete = flag(data, "auto_complete")
  result.paused = flag(data, "paused")
  result.running = flag(data, "running")
  result.maxAttempts = int0(data, "max_attempts")
  result.doneStatus = str(data, "done_status")
  if data.hasKey("entries") and data["entries"].kind == JArray:
    for row in data["entries"]:
      if row.kind != JObject or str(row, "id").len == 0 or str(row, "ticket_key").len == 0: continue
      var entry = AutoWorkEntry(id: str(row, "id"), ticketKey: str(row, "ticket_key"), summary: str(row, "summary"),
                             state: str(row, "state"), source: str(row, "source"),
                             lastError: str(row, "last_error"), completionNote: str(row, "completion_note"),
                             updatedAt: str(row, "updated_at"), attempts: int0(row, "attempts"),
                             maxAttempts: int0(row, "max_attempts"), chatId: chatIdOf(row),
                             resultCommented: flag(row, "result_commented"),
                             autoCompleted: flag(row, "auto_completed"))
      if row.hasKey("evidence") and row["evidence"].kind == JArray:
        for line in row["evidence"]:
          if line.kind == JString: entry.evidence.add line.getStr
      result.entries.add entry

proc stateLabel*(state: string): string =
  ## A queue state in plain words.
  case state
  of "queued": "Waiting"
  of "claimed", "dispatched": "Working"
  of "awaiting_approval": "Waiting for your approval"
  of "retry_wait": "Retrying soon"
  of "needs_owner": "Needs you"
  of "completing": "Closing the ticket"
  of "completed": "Done"
  of "cancelled": "Cancelled"
  of "failed": "Failed"
  else: state.replace("_", " ").capitalizeAscii

proc reasonLabel*(reason: string): string =
  ## Why an entry stopped, in plain words; a reason this build does not know keeps its own name.
  case reason
  of "": ""
  of "no_change_made": "Janus only read; the requested change did not happen."
  of "no_action": "Janus finished without doing anything it could verify."
  of "denied": "A policy refused the action."
  of "approval_rejected": "You rejected the approval."
  of "outcome_unknown", "ticket_comment_outcome_unknown", "ticket_completion_outcome_unknown":
    "The outcome could not be confirmed; check the ticket before retrying."
  of "ticket_comment_failed": "The result comment could not be posted."
  of "ticket_transition_unavailable": "The ticket cannot move to the done status."
  of "tickets_not_configured": "Jira is not connected to this Janus."
  of "max_attempts_reached": "Every attempt failed."
  of "claim_expired": "A dispatch was lost and is queued again."
  else: reason.replace("_", " ").capitalizeAscii & "."

proc refusalLabel*(code, sentence: string): string =
  ## Why a change was refused. The AI sends one sentence for every failed completion, so its code says more there.
  if sentence.len == 0 or code in ["ticket_completion_outcome_unknown", "ticket_transition_unavailable",
                                   "tickets_not_configured"]: reasonLabel(code)
  else: sentence

proc canRetry*(entry: AutoWorkEntry): bool = entry.state in ["needs_owner", "failed", "retry_wait"]
proc canCancel*(entry: AutoWorkEntry): bool = entry.state in ["queued", "retry_wait", "needs_owner", "awaiting_approval"]
proc canComplete*(entry: AutoWorkEntry): bool =
  entry.state == "completed" and not entry.autoCompleted and entry.completionNote == "auto_complete_off"
proc canOpenChat*(entry: AutoWorkEntry): bool =
  ## The ticket's chat holds what the owner must act on: an approval card, or the reason it needs them.
  entry.chatId.len > 0 and entry.state in ["awaiting_approval", "needs_owner"]

proc sourceLabel*(source: string): string =
  if source == "label": "from its janus label" else: "added by you"
