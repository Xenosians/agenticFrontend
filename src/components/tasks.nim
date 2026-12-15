## Tasks (owner decision 4 Dec 2026): "Tickets assigned to you plus unassigned open ones in your service-desk
## projects, newest first, filterable by status/project; each opens a detail with 'Work on it'".
##
## The list is read-only. "Work on it" shows Janus's one-line plan and the exact request it would run (owner decision
## 4 Dec 2026); the owner may edit the request, and "Do it" sends it in a new chat. Every change still needs approval.
include karax/prelude
import karax/kdom
import ../app/[types, work_bridge]
import ../api/work_overview
import icons

proc readNote(plan: WorkPlan): string =
  if not plan.commentsRead: "Read the ticket; its comments could not be read."
  elif plan.commentCount == 1: "Read the ticket and 1 comment."
  else: "Read the ticket and " & $plan.commentCount & " comments."

proc renderWorkPlan(state: AppState, key: string): VNode =
  ## Janus's plan and the request "Do it" sends; the owner may edit the request first.
  result = buildHtml(tdiv(class = "work-plan", role = "region", `aria-label` = cstring("Plan for " & key),
                          `aria-busy` = (if state.workPlanBusy: cstring"true" else: cstring"false"))):
    if state.workPlanBusy:
      p(class = "work-plan-status"): text "Reading the ticket and its comments…"
    elif state.workPlanError.len > 0:
      p(class = "operation-error", role = "alert"): text state.workPlanError
      tdiv(class = "work-plan-actions"):
        button(class = "secondary-action"):
          text "Close"
          proc onclick(event: Event, node: VNode) = closeWorkPlan(state)
    else:
      p(class = "work-plan-read"): text readNote(state.workPlan)
      p(class = "work-plan-line"):
        if not state.workPlan.fixed:
          strong: text "Plan: "
        text state.workPlan.plan
      tdiv(class = "plugin-field plugin-field-wide"):
        label(`for` = "workPlanRequest"): text "Request Janus will run"
        textarea(id = "workPlanRequest", class = "work-plan-request", rows = "3", maxlength = "600",
                 value = cstring(state.workPlanRequest), `aria-describedby` = "workPlanHint"):
          proc oninput(event: Event, node: VNode) = state.workPlanRequest = $node.value
        p(id = "workPlanHint", class = "plugin-field-hint"):
          text (if state.workPlan.fixed: "Write one thing Janus should do for this ticket. "
                else: "One step at a time. Edit it if needed. ") &
               "Each change it makes still asks for your approval."
      tdiv(class = "work-plan-actions"):
        button(class = "secondary-action"):
          text "Cancel"
          proc onclick(event: Event, node: VNode) = closeWorkPlan(state)
        button(class = "plugin-primary", disabled = state.workPlanRequest.len == 0):
          text "Do it"
          proc onclick(event: Event, node: VNode) = discard doWorkPlan(state)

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
    if state.workPlanKey == row.key:
      renderWorkPlan(state, row.key)
    else:
      p(class = "ticket-work-note"):
        # A no-break space keeps the quoted question on one line.
        text "Janus reads the ticket and its comments, tells you in one line what it will do and shows the " &
             "request before running it. Changes need your approval, and so does moving it to Done."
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
    # The shared page column (as Search, Store and the dashboards): the same inset, top and width.
    tdiv(class = "developer-view tasks-page"):
      tdiv(class = "page-header tasks-header"):
        tdiv:
          h2(class = "page-title"): text "Tasks"
          p(class = "page-description tasks-note"):
            text "Jira tickets assigned to you and unassigned open ones in your service-desk projects, newest first."
        tdiv(class = "page-actions tasks-header-actions"):
          button(class = "plugin-primary", `aria-label` = "Create Jira ticket"):
            text "Create ticket"
            proc onclick(event: Event, node: VNode) = discard createTicketChat(state)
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
