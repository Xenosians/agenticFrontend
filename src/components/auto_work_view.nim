## The owner's ticket Auto-work panel on the Automation page: the queue's switches, adding a ticket, and each
## entry's state with its evidence. Shown only to the machine owner; another account sees one line saying so.
include karax/prelude
import std/[strutils]
import ../app/types
import ../app/auto_work
import ../app/auto_work_bridge
import ../app/auth_bridge

proc renderSwitch(state: AppState, key, label, hint: string, value: bool): VNode =
  result = buildHtml(label(class = "ticket-queue-switch", `data-switch` = cstring(key))):
    input(`type` = "checkbox", checked = value, disabled = autoWorkBusy(state),
          `aria-describedby` = cstring("ticket-queue-hint-" & key)):
      proc onchange(event: Event, n: VNode) = discard setQueueSwitch(state, key, not value)
    span: text label
    small(id = cstring("ticket-queue-hint-" & key), class = "ticket-queue-hint"): text hint

proc renderEntryActions(state: AppState, entry: AutoWorkEntry): VNode =
  ## Its own proc so each row's buttons close over that row's id (a loop variable would be the last row's).
  let id = entry.id
  let key = entry.ticketKey
  let chatId = entry.chatId
  result = buildHtml(tdiv(class = "ticket-queue-actions")):
    if canOpenChat(entry):
      # The approval card (or why the ticket needs the owner) is in the ticket's own auto-work chat.
      button(class = "secondary-action", `aria-label` = cstring("Open the chat of " & key)):
        text "Open chat"
        proc onclick(event: Event, n: VNode) = discard selectChat(state, chatId)
    if canRetry(entry):
      button(class = "secondary-action", disabled = autoWorkBusy(state), `aria-label` = cstring("Retry " & key)):
        text "Retry"
        proc onclick(event: Event, n: VNode) = discard actOnEntry(state, id, "retry", key)
    if canCancel(entry):
      button(class = "secondary-action", disabled = autoWorkBusy(state), `aria-label` = cstring("Cancel " & key)):
        text "Cancel"
        proc onclick(event: Event, n: VNode) = discard actOnEntry(state, id, "cancel", key)
    if canComplete(entry):
      button(class = "secondary-action", disabled = autoWorkBusy(state), `aria-label` = cstring("Mark " & key & " done")):
        text "Mark done"
        proc onclick(event: Event, n: VNode) = discard actOnEntry(state, id, "complete", key)

proc renderEntry(state: AppState, entry: AutoWorkEntry): VNode =
  result = buildHtml(li(class = "ticket-queue-entry", `data-state` = cstring(entry.state),
                        `data-ticket` = cstring(entry.ticketKey))):
    tdiv(class = "ticket-queue-entry-text"):
      strong: text entry.ticketKey
      if entry.summary.len > 0:
        span: text " · " & entry.summary
      small(class = "ticket-queue-meta"):
        text stateLabel(entry.state) & " · " & sourceLabel(entry.source) &
          (if entry.maxAttempts > 0: " · attempt " & $entry.attempts & " of " & $entry.maxAttempts else: "") &
          (if entry.resultCommented: " · result commented" else: "") &
          (if entry.autoCompleted: " · moved to done" else: "")
      if reasonLabel(entry.lastError).len > 0 and entry.state notin ["completed", "cancelled"]:
        small(class = "ticket-queue-reason"): text reasonLabel(entry.lastError)
      if entry.evidence.len > 0:
        ul(class = "ticket-queue-evidence", `aria-label` = cstring("What Janus did on " & entry.ticketKey)):
          for line in entry.evidence:
            li: text line
    renderEntryActions(state, entry)

proc renderAutoWork*(state: AppState): VNode =
  let panel = state.autoWork
  result = buildHtml(section(class = "ticket-queue", `aria-label` = "Ticket auto-work")):
    tdiv(class = "automation-board-header"):
      h3(class = "automation-board-title"): text "Ticket auto-work"
      button(class = "secondary-action", disabled = autoWorkBusy(state)):
        text (if state.autoWorkLoading: "Reading…" else: "Refresh queue")
        proc onclick(event: Event, n: VNode) = discard refreshAutoWork(state)
    if state.autoWorkOwnerOnly:
      p(class = "operation-note", role = "status"):
        text "Ticket auto-work belongs to this machine's owner account."
    else:
      if state.autoWorkErrorText.len > 0:
        p(class = "operation-error", role = "alert"): text state.autoWorkErrorText
      if state.autoWorkNotice.len > 0:
        p(class = "operation-note", role = "status"): text state.autoWorkNotice
      if not panel.loaded:
        p(class = "operation-note", role = "status"):
          text (if state.autoWorkLoading: "Reading the queue…" else: "The queue has not been read yet.")
      else:
        p(class = "operation-note"):
          text "Open tickets labelled janus are picked up on their own. Reads and ticket comments run without " &
            "asking; every other change waits for your approval."
        tdiv(class = "ticket-queue-switches"):
          renderSwitch(state, "enabled", "Auto-work", "Take and run queued tickets.", panel.enabled)
          renderSwitch(state, "auto_complete", "Move finished tickets to " &
            (if panel.doneStatus.len > 0: panel.doneStatus else: "Done"),
            "Only after Janus commented what it did, with evidence.", panel.autoComplete)
          renderSwitch(state, "paused", "Pause", "Keep the queue, run nothing new.", panel.paused)
        tdiv(class = "automation-board-pause-row ticket-queue-add"):
          label(class = "visually-hidden", `for` = "ticketQueueKey"): text "Ticket key to queue"
          input(id = "ticketQueueKey", class = "workflow-name", value = cstring(state.autoWorkKey),
                maxlength = "40", placeholder = "Ticket key, e.g. SUP-41", disabled = autoWorkBusy(state)):
            proc oninput(event: Event, n: VNode) = state.autoWorkKey = $n.value
          button(class = "secondary-action", disabled = autoWorkBusy(state) or state.autoWorkKey.strip.len == 0):
            text (if state.autoWorkSending: "Sending…" else: "Queue ticket")
            proc onclick(event: Event, n: VNode) = discard queueTicket(state)
        if panel.entries.len == 0:
          p(class = "operation-note"): text "No tickets yet."
        else:
          ul(class = "ticket-queue-entries"):
            for index in countdown(panel.entries.high, 0):
              renderEntry(state, panel.entries[index])
