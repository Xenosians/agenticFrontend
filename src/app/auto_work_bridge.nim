## Loads the owner's ticket Auto-work queue and sends its changes. Every answer is bound to the request that asked
## for it (a stale one is dropped). A change is sent once; its result is read back from the queue, and a change
## whose answer is lost is never resent: the panel says so and shows what the server holds.
include karax/prelude
import std/[asyncjs, json, strutils]
import ../api/auto_work as autoWorkApi
import ../api/http_call
import auto_work
import types
import request_context

proc autoWorkBusy*(state: AppState): bool =
  state.autoWorkLoading or state.autoWorkSending

proc ownerOnly(state: AppState, error: ref AutoWorkError): bool =
  if error.status == 403 and error.code == "ticket_queue_owner_only":
    state.autoWorkOwnerOnly = true
    state.autoWork = AutoWorkPanel()
    return true

proc readQueue(state: AppState, keepMessages: bool) {.async.} =
  if not state.auth.authenticated or state.autoWorkLoading: return
  let request = beginAutoWorkRequest(state)
  state.autoWorkLoading = true
  if not keepMessages:
    state.autoWorkErrorText = ""
    state.autoWorkNotice = ""
  redraw(kxi)
  try:
    let panel = parseAutoWork(await autoWorkApi.fetchAutoWork())
    if not matchesAutoWorkRequest(state, request): return
    state.autoWork = panel
    state.autoWorkOwnerOnly = false
  except AutoWorkError as exc:
    if matchesAutoWorkRequest(state, request) and not ownerOnly(state, exc):
      state.autoWorkErrorText = "The auto-work queue could not be read (HTTP " & $exc.status & ")."
  except CatchableError as exc:
    if matchesAutoWorkRequest(state, request): state.autoWorkErrorText = exc.msg
  finally:
    if matchesAutoWorkRequest(state, request): state.autoWorkLoading = false
    redraw(kxi)

proc refreshAutoWork*(state: AppState) {.async.} =
  await readQueue(state, keepMessages = false)

proc sendQueueChange(state: AppState, what, path: string, payload: JsonNode) {.async.} =
  if not state.auth.authenticated or autoWorkBusy(state): return
  let request = beginAutoWorkRequest(state)
  let csrf = state.auth.csrfToken
  state.autoWorkSending = true
  state.autoWorkErrorText = ""
  state.autoWorkNotice = ""
  redraw(kxi)
  var readBack = true
  try:
    discard await autoWorkApi.postAutoWork(path, payload, csrf)
    if not matchesAutoWorkRequest(state, request): return
    state.autoWorkNotice = what & "."
  except AutoWorkError as exc:
    if not matchesAutoWorkRequest(state, request): return
    if ownerOnly(state, exc):
      readBack = false
    elif exc.code.len > 0 and exc.code != "invalid_ticket_queue_request" and
        (exc.status in 400..499 or exc.message.len > 0):
      # A refusal the AI named, with any status. When the AI did not answer, Phoenix says so without a sentence, and
      # nobody knows what happened: that stays unconfirmed below.
      state.autoWorkErrorText = refusalLabel(exc.code, exc.message)
    elif exc.status == 422:
      state.autoWorkErrorText = "The request was not accepted. Check the ticket key and try again."
      readBack = false
    else:
      state.autoWorkErrorText = what & " is unconfirmed (HTTP " & $exc.status & "). The queue below shows what " &
        "the server holds now; nothing is sent again."
  except BackendUnreachable:
    if matchesAutoWorkRequest(state, request):
      state.autoWorkErrorText = what & " is unconfirmed: the server did not answer. The queue below shows what " &
        "it holds now; nothing is sent again."
  except CatchableError as exc:
    if matchesAutoWorkRequest(state, request): state.autoWorkErrorText = exc.msg
  finally:
    if matchesAutoWorkRequest(state, request): state.autoWorkSending = false
  if readBack and matchesAccount(state, request.account):
    await readQueue(state, keepMessages = true)
  else:
    redraw(kxi)

proc setQueueSwitch*(state: AppState, key: string, value: bool) {.async.} =
  let what = case key
    of "enabled": (if value: "Auto-work turned on" else: "Auto-work turned off")
    of "auto_complete": (if value: "Finished tickets now move to Done" else: "Finished tickets now stay open")
    of "paused": (if value: "Auto-work paused" else: "Auto-work resumed")
    else: "Setting saved"
  await sendQueueChange(state, what, "config", %*{key: value})

proc queueTicket*(state: AppState) {.async.} =
  let key = state.autoWorkKey.strip.toUpperAscii
  if key.len == 0 or key.len > 40 or not key.contains('-'):
    state.autoWorkErrorText = "Write a ticket key such as SUP-41."
    redraw(kxi)
    return
  await sendQueueChange(state, key & " queued", "enqueue", %*{"ticket_key": key})
  if state.autoWorkErrorText.len == 0: state.autoWorkKey = ""

proc actOnEntry*(state: AppState, entryId, action, ticketKey: string) {.async.} =
  let what = case action
    of "retry": ticketKey & " queued again"
    of "cancel": ticketKey & " cancelled"
    else: ticketKey & " marked complete"
  await sendQueueChange(state, what, "entries/" & action, %*{"entry_id": entryId})
