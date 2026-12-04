## Tasks (owner decision 4 Dec 2026): "Tickets assigned to you plus unassigned open ones in your service-desk
## projects, newest first, filterable by status/project; each opens a detail with 'Work on it'".
##
## The list is read-only. "Work on it" opens a new chat with the ticket's request ready to send; Janus asks
## "Do it?" before any change, and every change still needs the usual approval.
include karax/prelude
import karax/kdom
import ../app/[types, work_bridge]
import ../api/work_overview
import icons

proc renderTicketDetail(state: AppState, row: TicketRow): VNode =
  result = buildHtml(tdiv(class = "ticket-detail", role = "region", `aria-label` = cstring("Ticket " & row.key))):
    dl(class = "ticket-facts"):
      # The row already shows status and assignee; the detail adds the rest.
      for (label, value) in [("Type", row.kind), ("Priority", row.priority), ("Project", row.project),
                             ("Created", row.created)]:
        if value.len > 0:
          tdiv(class = "ticket-fact"):
            dt: text label
            dd: text value
    p(class = "ticket-work-note"):
      # A no-break space keeps the quoted question on one line.
      text "Janus reads the ticket and its comments, tells you in one line what it will do and asks " &
           "\"Do\u00A0it?\" before changing anything. Changes need your approval, and so does moving it to Done."
    button(class = "plugin-primary", `aria-label` = cstring("Work on " & row.key)):
      icon("chat", 16)
      text "Work on it"
      proc onclick(event: Event, node: VNode) = discard workOnTicket(state, row.key)

proc renderTicketRow(state: AppState, row: TicketRow): VNode =
  ## Its own proc, so each row's click keeps its own ticket.
  let open = state.openTicketKey == row.key
  result = buildHtml(li(class = (if open: cstring"ticket-row open" else: cstring"ticket-row"))):
    button(class = "ticket-row-button", `aria-expanded` = (if open: cstring"true" else: cstring"false"),
           `aria-controls` = cstring("ticket-" & row.key)):
      span(class = "ticket-key"): text row.key
      span(class = "ticket-summary"): text row.summary
      span(class = "ticket-status"): text row.status
      span(class = "ticket-assignee"): text (if row.assignee.len > 0: row.assignee else: "Unassigned")
      span(class = "ticket-chevron", `aria-hidden` = "true"):
        icon(if open: "chevron-down" else: "chevron-right", 14)
      proc onclick(event: Event, node: VNode) =
        state.openTicketKey = (if open: "" else: row.key)
    if open:
      tdiv(id = cstring("ticket-" & row.key)):
        renderTicketDetail(state, row)

proc renderTasksPanel*(state: AppState): VNode =
  result = buildHtml(section(class = "conversation tasks-view", `aria-label` = "Jira tickets")):
    tdiv(class = "page-header tasks-header"):
      tdiv:
        h2(class = "page-title"): text "Tasks"
        p(class = "page-description tasks-note"):
          text "Jira tickets assigned to you and unassigned open ones in your service-desk projects, newest first."
      button(class = "secondary-action", disabled = state.ticketQueueBusy):
        text (if state.ticketQueueBusy: "Loading…" else: "Refresh")
        proc onclick(event: Event, node: VNode) = discard refreshTicketQueue(state)
    form(class = "tasks-filters", role = "search", `aria-label` = "Filter tickets"):
      tdiv(class = "plugin-field"):
        label(`for` = "ticketStatusFilter"): text "Status"
        input(id = "ticketStatusFilter", `type` = "text", placeholder = "Any open status",
              value = cstring(state.ticketStatusFilter), maxlength = "100"):
          proc oninput(event: Event, node: VNode) = state.ticketStatusFilter = $node.value
      tdiv(class = "plugin-field"):
        label(`for` = "ticketProjectFilter"): text "Project"
        input(id = "ticketProjectFilter", `type` = "text", placeholder = "Any, or a key like SUP",
              value = cstring(state.ticketProjectFilter), maxlength = "20"):
          proc oninput(event: Event, node: VNode) = state.ticketProjectFilter = $node.value
      button(class = "secondary-action", `type` = "submit", disabled = state.ticketQueueBusy):
        text "Apply"
      proc onsubmit(event: Event, node: VNode) =
        event.preventDefault()
        discard refreshTicketQueue(state)
    if state.ticketQueueError.len > 0:
      p(class = "operation-error", role = "alert"): text state.ticketQueueError
    elif state.ticketQueueLoaded and state.ticketQueue.tickets.len == 0:
      p(class = "tasks-empty"): text "No open tickets for you or unassigned in your service-desk projects."
    if state.ticketQueue.tickets.len > 0:
      ul(class = "ticket-list", `aria-label` = "Tickets"):
        li(class = "ticket-list-head", `aria-hidden` = "true"):
          span: text "Key"
          span: text "Summary"
          span: text "Status"
          span: text "Assignee"
          span: text ""
        for row in state.ticketQueue.tickets:
          renderTicketRow(state, row)
    if state.ticketQueue.truncated:
      p(class = "tasks-note"): text "Showing the newest 25. Filter by status or project to see others."
