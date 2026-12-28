## The Run graph dashboard (owner, 28 Dec 2026): what Janus did for each request, drawn on the graph every request
## moves through, with each step's reason, time and tokens, and the same run as OpenTelemetry data.
include karax/prelude
import std/options
import karax/vstyles
import ../app/types
import ../app/browser
import ../app/operations_snapshot
import ../app/run_graph
import ../app/run_graph_layout
import ../app/run_graph_bridge

proc px(value: int): cstring = cstring($value & "px")
proc percent(value: float): cstring = cstring($value & "%")

proc chosenRun(page: RunGraphPage): RunTrace =
  ## The run the owner chose, or the newest.
  for trace in page.runs.traces:
    if runKey(trace) == page.chosen: return trace
  page.runs.traces[0]

proc renderRunRow(state: AppState, trace: RunTrace, chosen: bool): VNode =
  # One invocation per run, so the click keeps its own run.
  result = buildHtml(li):
    button(class = "run-row", `aria-current` = (if chosen: cstring"true" else: cstring"false")):
      strong: text runTitle(trace)
      span(class = "run-row-meta"):
        text runStatusText(trace) & " · " & $shortTimestamp(cstring(trace.startedAt))
      proc onclick(event: Event, node: VNode) =
        state.runGraphPage.chosen = runKey(trace)
        state.runGraphPage.node = ""
        state.runGraphPage.step = ""

proc edgeClass(page: RunGraphPage, trace: RunTrace, edge: RunEdge): string =
  if edge in trace.edges: "run-edge taken"
  elif page.node in [edge.source, edge.target]: "run-edge near"
  else: "run-edge"

proc renderEdges(page: RunGraphPage, trace: RunTrace): VNode =
  ## Every way a run can go. The chosen node's own edges, then the way this run took, are drawn over the others.
  var edges = trace.edges
  for edge in page.edges:
    if edge notin edges: edges.add edge
  result = buildHtml(svg(class = "run-edges", `aria-hidden` = "true", width = cstring($graphWidth),
                         height = cstring($graphHeight))):
    for layer in ["run-edge", "run-edge near", "run-edge taken"]:
      for edge in edges:
        let line = edgePath(edge)
        if line.len > 0 and edgeClass(page, trace, edge) == layer:
          g(class = cstring(layer)):
            path(d = cstring(line))
            path(class = "run-arrow", d = cstring(arrowPath(edge)))

proc renderNode(state: AppState, trace: RunTrace, name: string): VNode =
  let box = nodeBox(name)
  let used = runNodeUse(trace, name)
  let chosen = state.runGraphPage.node == name
  result = buildHtml(button(class = "run-node", `data-node` = cstring(name), `data-state` = cstring($used.state),
      `aria-pressed` = (if chosen: cstring"true" else: cstring"false"),
      style = style((StyleAttr.left, px(box.x)), (StyleAttr.top, px(box.y)), (StyleAttr.width, px(box.width)),
                    (StyleAttr.height, px(nodeHeight))))):
    span(class = "run-node-label"): text runNodeLabel(name)
    span(class = "run-node-text"): text runNodeText(used)
    proc onclick(event: Event, node: VNode) =
      state.runGraphPage.node = if chosen: "" else: name

proc renderAbout(state: AppState, trace: RunTrace): VNode =
  let name = state.runGraphPage.node
  result = buildHtml(p(class = "run-about", `aria-live` = "polite")):
    if name.len == 0:
      text "Choose a node to see what it is for and which steps ran there."
    else:
      text runNodeAbout(name) & (if runNodeUse(trace, name).state == rnIdle: " This run did not use it." else: "")

proc renderStep(state: AppState, step: RunStep, key: string, length: float): VNode =
  let opened = state.runGraphPage.step == key
  let marked = state.runGraphPage.node == step.node
  let (left, width) = runBar(step, length)
  result = buildHtml(li(class = (if marked: cstring"run-line marked" else: cstring"run-line"),
                        `data-depth` = cstring($step.depth), `data-state` = cstring($runStepState(step)))):
    button(class = "run-line-open", `aria-expanded` = (if opened: cstring"true" else: cstring"false")):
      span(class = "run-line-label"): text runStepLabel(step)
      if step.durationMs.isSome:
        span(class = "run-line-time"): text durationLabel(step.durationMs)
      span(class = "run-line-why"): text runStepWhy(step)
      span(class = "run-bar", `aria-hidden` = "true"):
        span(style = style((StyleAttr.left, percent(left)), (StyleAttr.width, percent(width))))
      proc onclick(event: Event, node: VNode) =
        state.runGraphPage.step = if opened: "" else: key
    if opened:
      let facts = runStepFacts(step)
      if facts.len == 0:
        p(class = "run-facts"): text "Nothing else was recorded."
      else:
        dl(class = "run-facts"):
          for (name, value) in facts:
            tdiv:
              dt: text name
              dd: text value

proc renderPart(state: AppState, steps: seq[RunStep], durationMs: float, title, note, prefix: string): VNode =
  let length = runLength(steps, durationMs)
  result = buildHtml(section(class = "run-part")):
    tdiv(class = "run-part-heading"):
      h4: text title
      if note.len > 0:
        span(class = "run-row-meta"): text note
    ol(class = "run-lines"):
      for index, step in steps:
        renderStep(state, step, (if step.spanId.len > 0: step.spanId else: prefix & $index), length)

proc renderRun(state: AppState, trace: RunTrace): VNode =
  result = buildHtml(section(class = "run-detail", `aria-label` = "Run")):
    tdiv(class = "run-heading"):
      tdiv(class = "run-heading-text"):
        tdiv(class = "run-title"):
          h3: text runTitle(trace)
          span(class = "capability-badge"): text runStatusText(trace)
        p(class = "run-row-meta"):
          text (if trace.attempt > 1: "Attempt " & $trace.attempt & " · " else: "") &
            $localTimestamp(cstring(trace.startedAt)) & " · " & durationLabel(some(trace.durationMs)) & " · " &
            runTraceTokenLabel(trace)
      button(class = "secondary-action", disabled = state.runGraphPage.exporting,
             title = "The same steps as OTLP/JSON, for any OpenTelemetry viewer"):
        text (if state.runGraphPage.exporting: "Downloading…" else: "Download OpenTelemetry data")
        proc onclick(event: Event, node: VNode) = discard downloadRun(state, trace.jobId)
    if trace.truncated:
      p(class = "operation-note", role = "status"): text "Only the first steps were recorded."
    tdiv(class = "run-body"):
      tdiv(class = "run-graph-column"):
        tdiv(class = "run-canvas", role = "group", `aria-label` = "Graph of this run",
             style = style((StyleAttr.width, px(graphWidth)), (StyleAttr.height, px(graphHeight)))):
          renderEdges(state.runGraphPage, trace)
          for name in runGraphNodes:
            renderNode(state, trace, name)
        renderAbout(state, trace)
      tdiv(class = "run-step-column"):
        renderPart(state, trace.steps, trace.durationMs, "Steps", "", "step-")
        for index, part in trace.later:
          renderPart(state, part.steps, part.durationMs, "Your decision",
                     $shortTimestamp(cstring(part.startedAt)) & " · " & durationLabel(some(part.durationMs)),
                     "decision-" & $index & "-")

proc renderRunGraphPanel*(state: AppState): VNode =
  let page = state.runGraphPage
  result = buildHtml(section(class = "conversation")):
    tdiv(class = "developer-view run-graph-panel"):
      tdiv(class = "page-header developer-view-header"):
        tdiv:
          h2(class = "page-title"): text "Run graph"
          p(class = "page-description"): text "What Janus did for each request, step by step, and why."
        button(class = "secondary-action", disabled = page.loading, `aria-label` = "Refresh runs"):
          text (if page.loading: "Refreshing…" else: "Refresh")
          proc onclick(event: Event, node: VNode) = discard refreshRuns(state)
      if page.error.len > 0:
        p(class = "operation-error", role = "alert"): text page.error
      if not page.loaded:
        if page.loading:
          p(class = "operation-note", role = "status"): text "Reading the recorded runs…"
      elif not page.runs.enabled:
        tdiv(class = "empty-card"): text "Step recording is off on this Janus."
      elif page.runs.traces.len == 0:
        tdiv(class = "empty-card"): text "No runs recorded yet. Ask Janus something in a chat and it appears here."
      else:
        let chosen = chosenRun(page)
        tdiv(class = "run-layout"):
          ol(class = "run-list", `aria-label` = "Runs"):
            for trace in page.runs.traces:
              renderRunRow(state, trace, runKey(trace) == runKey(chosen))
          renderRun(state, chosen)
