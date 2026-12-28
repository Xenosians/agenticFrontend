## The Run graph dashboard's own logic: reading nested steps, the owner's later decision and the static graph, saying
## what each step decided, and where nodes, edges and timeline bars are drawn.
import std/[json, options, sequtils, strutils, unittest]
import ../src/app/run_graph
import ../src/app/run_graph_layout

const job = "0123456789abcdef0123456789abcdef"

proc span(node, id, parent: string, started: float, extra = %*{}): JsonNode =
  result = %*{"node": node, "span_id": id, "parent_id": parent, "started_ms": started, "duration_ms": nil}
  for key, value in extra: result[key] = value

# A change Janus proposed and the owner approved later, in the shape services/run_graph.py read_traces() answers.
proc approvedRun(decided = true): JsonNode =
  result = %*{
    "schema": "janus-run-trace.v1", "job_id": job, "attempt": 1, "status": "approval_required",
    "trace_id": "d38b932bf4c244a9bfc44515c5b69657", "root_span_id": "root", "truncated": false,
    "started_at": "2026-12-28T16:58:12Z", "started_unix_ms": 1798477092999, "duration_ms": 4000.0,
    "spans": [
      span("request", "s1", "root", 0.0),
      span("calculator", "s2", "root", 1.0, %*{"outcome": "not_a_calculation"}),
      span("selector", "s3", "root", 2.0, %*{"candidates": 1, "capabilities": 2, "fallback": false}),
      span("router", "s4", "root", 3.0, %*{"duration_ms": 1500.0, "model": "cc/claude-sonnet-5-5", "outcome": "success",
        "provider": "anthropic", "input_tokens": 2100, "output_tokens": 180, "first_token_ms": 400.0}),
      span("target_resolution", "s5", "root", 1510.0, %*{"duration_ms": 90.0, "outcome": "resolved"}),
      span("specialist", "s6", "root", 1600.0, %*{"duration_ms": 1400.0, "agent": "proxmox-specialist",
        "tool": "proxmox_guest_start", "status": "approval_required"}),
      span("specialist", "s7", "s6", 1601.0, %*{"duration_ms": 1200.0, "agent": "proxmox-specialist",
        "model": "own-model", "provider": "custom", "outcome": "success", "input_tokens": 900, "estimated": true}),
      span("semantic_guard", "s8", "s6", 2900.0, %*{"tool": "proxmox_guest_start", "status": "allowed",
        "decision": "allowed_exact"}),
      span("gateway", "s9", "s6", 2950.0, %*{"duration_ms": 40.0, "tool": "proxmox_guest_start",
        "status": "approval_required", "approval_required": true, "approval_id": "1a2b3c4d"}),
      span("synthesis", "s10", "root", 3010.0, %*{"duration_ms": 900.0, "status": "approval_required"}),
      span("answer", "s11", "root", 3990.0, %*{"status": "approval_required"})],
    "edges": [{"source": "request", "target": "calculator"}, {"source": "gateway", "target": "approval"},
              {"source": "gateway", "target": "nowhere"}, "not an edge"],
    "continuations": []}
  if decided:
    result["continuations"] = %*[
      {"schema": "janus-run-trace-continuation.v1", "parent_span_id": "s9", "status": "succeeded",
       "started_at": "2026-12-28T17:20:00Z", "duration_ms": 2100.0,
       "spans": [span("approval", "c1", "s9", 0.0, %*{"tool": "proxmox_guest_start", "status": "approved"}),
                 span("tool", "c2", "s9", 5.0, %*{"duration_ms": 2000.0, "tool": "proxmox_guest_start",
                   "status": "success"}),
                 span("answer", "c3", "s9", 2090.0, %*{"status": "succeeded"})]},
      {"schema": "something-else", "spans": []}]

proc read(row: JsonNode): RunTrace =
  parseRunGraph(%*{"enabled": true, "traces": [row]}).traces[0]

let run = read(approvedRun())

suite "reading a run":
  test "steps know what they ran inside, and an unknown edge is left out":
    check run.steps.mapIt(it.depth) == @[0, 0, 0, 0, 0, 0, 1, 1, 1, 0, 0]
    check run.edges.mapIt((it.source, it.target)) == @[("request", "calculator"), ("gateway", "approval")]
    check run.traceId == "d38b932bf4c244a9bfc44515c5b69657"
    check run.steps[6].provider == "custom" and run.steps[6].estimated and not run.steps[3].estimated

  test "the owner's later decision is a part of the same run":
    check run.later.len == 1
    check run.later[0].steps.mapIt(it.node) == @["approval", "tool", "answer"]
    check run.later[0].steps.allIt(it.depth == 0)
    check run.later[0].startedAt == "2026-12-28T17:20:00Z"

  test "a run stored before steps had ids still reads":
    let old = read(%*{"schema": "janus-run-trace.v1", "job_id": job, "attempt": 1, "status": "success",
      "duration_ms": 10.0, "spans": [{"node": "router", "started_ms": 1.0}, {"node": "answer", "started_ms": 2.0}]})
    check old.steps.mapIt(it.depth) == @[0, 0]
    check old.edges.len == 0 and old.later.len == 0

  test "the graph's edges come from the server; one between unknown nodes is left out":
    check parseRunEdges(%*{"schema": "janus-run-graph.v1",
      "edges": [{"source": "selector", "target": "router", "when": "candidates or full catalog"},
                {"source": "router", "target": "nowhere", "when": "?"}]}) ==
      @[RunEdge(source: "selector", target: "router")]
    expect ValueError: discard parseRunEdges(%*["no"])
    expect ValueError: discard parseRunEdges(%*{"schema": "other", "edges": []})

  test "each run has its own key, also one stored without a trace id":
    check runKey(run) == "d38b932bf4c244a9bfc44515c5b69657"
    check runKey(RunTrace(jobId: job, attempt: 2)) == job & "-2"

suite "what a run says":
  test "its status is the latest decision; a change without one only says that Janus asked":
    check runStatusText(run) == "Completed" and runPending(run) == 0 and runState(run) == rnUsed
    # Not "awaiting": an old run's decision was made before decisions were recorded.
    let waiting = read(approvedRun(decided = false))
    check runStatusText(waiting) == "Asked for approval" and runPending(waiting) == 1
    check runState(waiting) == rnWaiting
    check runState(RunTrace(status: "error")) == rnFailed and runState(RunTrace(status: "running")) == rnRunning
    check runState(RunTrace(status: "denied")) == rnRefused
    check runStatusText(RunTrace(status: "denied")) == "Refused"

  test "two proposed changes, one decided: the run still says that Janus asked":
    var two = run
    two.steps.add RunStep(node: "gateway", spanId: "s99", tool: "x", approvalRequired: true)
    check runPending(two) == 1 and runStatusText(two) == "Asked for approval"
    check runNodeUse(two, "approval").state == rnWaiting
    check runStatusText(RunTrace(status: "clarification_required")) == "Asked a question"
    check runStatusText(RunTrace(status: "running")) == "Running"
    check runStatusText(RunTrace(status: "rate_limited")) == "Rate limited"
    check runStatusText(RunTrace()) == "Unknown"

  test "its title is what it used":
    check runTitle(run) == "proxmox_guest_start"
    check runTitle(RunTrace(steps: @[RunStep(node: "calculator", outcome: "percentage_of")])) == "Exact calculation"
    check runTitle(RunTrace(steps: @[RunStep(node: "synthesis", outcome: "conversation")])) == "Answered directly"
    check runTitle(RunTrace(status: "running", steps: @[RunStep(node: "request")])) == "Working on it"
    check runTitle(RunTrace(status: "error", steps: @[RunStep(node: "request")])) == "No tool used"
    check runTitle(RunTrace(steps: @[RunStep(node: "tool", tool: "a"), RunStep(node: "tool", tool: "b"),
                                     RunStep(node: "tool", tool: "a"), RunStep(node: "tool", tool: "c")])) ==
      "a, b and 1 more"

  test "each node is shown once with its own time, not the time of the model call inside it":
    let specialist = runNodeUse(run, "specialist")
    check specialist.steps == 1 and specialist.durationMs == some(1400.0) and specialist.state == rnUsed
    check runNodeUse(run, "repair").state == rnIdle and runNodeUse(run, "repair").steps == 0
    check runNodeUse(run, "approval").state == rnUsed
    check runNodeUse(read(approvedRun(decided = false)), "approval").state == rnWaiting

  test "a retry that worked is not a failure; one failed specialist of two is":
    let retried = RunTrace(steps: @[
      RunStep(node: "router", model: "m", outcome: "error", errorType: "timeouterror", durationMs: some(5.0)),
      RunStep(node: "router", model: "m", outcome: "success", durationMs: some(7.0))])
    check runNodeUse(retried, "router") == RunNodeUse(state: rnUsed, steps: 2, durationMs: some(12.0))
    let two = RunTrace(steps: @[RunStep(node: "specialist", status: "error"), RunStep(node: "specialist", status: "success")])
    check runNodeUse(two, "specialist").state == rnFailed
    check runNodeUse(RunTrace(steps: @[RunStep(node: "semantic_guard", status: "denied")]), "semantic_guard").state ==
      rnRefused
    check runNodeUse(RunTrace(steps: @[RunStep(node: "tool", open: true)]), "tool").state == rnRunning

  test "a repair counts once: its reason and its model call are one repair":
    let repaired = RunTrace(steps: @[RunStep(node: "repair", reason: "required_value_unbound"),
                                     RunStep(node: "repair", model: "m", outcome: "success", durationMs: some(9.0))])
    check runNodeUse(repaired, "repair").steps == 1

  test "a node shows its time, or what stopped it":
    check runNodeText(runNodeUse(run, "specialist")) == "1.40 s"
    check runNodeText(runNodeUse(run, "repair")) == "Not used"
    check runNodeText(runNodeUse(run, "request")) == "Done"
    check runNodeText(RunNodeUse(state: rnUsed, steps: 2, durationMs: some(3100.0))) == "2 steps · 3.10 s"
    check runNodeText(RunNodeUse(state: rnWaiting)) == "No decision"
    check runNodeText(RunNodeUse(state: rnFailed, steps: 1, durationMs: some(1.0))) == "Failed"
    check runNodeText(RunNodeUse(state: rnRefused, steps: 1)) == "Refused"
    check runNodeText(RunNodeUse(state: rnRunning, steps: 1)) == "Working"

  test "a step that was not needed says so, and your own rejection is not called a refusal":
    check runNodeText(runNodeUse(run, "calculator")) == "Not needed"
    let looked = RunTrace(steps: @[RunStep(node: "target_resolution", outcome: "not_needed", durationMs: some(0.1))])
    check runNodeText(runNodeUse(looked, "target_resolution")) == "Not needed"
    let rejected = RunTrace(status: "rejected", steps: @[RunStep(node: "approval", tool: "x", status: "rejected")])
    check runNodeText(runNodeUse(rejected, "approval")) == "Rejected"
    check $runState(rejected) == "rejected" and runStatusText(rejected) == "Rejected"

  test "every node says what it is for, in words a user knows":
    for node in runGraphNodes:
      check runNodeAbout(node).endsWith(".")
      for internal in ["Phoenix", "contract", "gateway", "SemanticGuard", "delegation"]:
        check internal notin runNodeAbout(node)

  test "every node says why in plain words":
    check runStepWhy(run.steps[0]) == "Your message reached Janus"
    check runStepWhy(run.steps[1]) == "Not an exact calculation"
    check runStepWhy(RunStep(node: "calculator", outcome: "percentage_of")) == "Calculated exactly, without a model"
    check runStepWhy(run.steps[3]) == "Planned the work"
    check runStepWhy(RunStep(node: "router", outcome: "reviewed_workflow")) == "A reviewed workflow brought its own plan"
    check runStepWhy(RunStep(node: "router", model: "m", outcome: "budget_rejected")) ==
      "The model did not answer (budget rejected)"
    check runStepWhy(RunStep(node: "repair", reason: "required_value_unbound")) ==
      "The plan left out a value it needed; one repair was allowed"
    check runStepWhy(RunStep(node: "repair", reason: "question_not_needed")) ==
      "The plan asked a question it did not need; one repair was allowed"
    check runStepWhy(RunStep(node: "repair", model: "m", outcome: "success")) == "Wrote a corrected plan"
    check runStepWhy(run.steps[4]) == "Found the target you named"
    check runStepWhy(RunStep(node: "target_resolution", outcome: "ambiguous")) == "More than one target matched"
    check runStepWhy(RunStep(node: "target_resolution", outcome: "not_found")) == "No target matched the name"
    check runStepWhy(RunStep(node: "target_resolution", outcome: "not_needed")) == "No target to look up"
    check runStepWhy(run.steps[6]) == "Decided what to do"
    check runStepWhy(run.later[0].steps[0]) == "You approved proxmox_guest_start"
    check runStepWhy(RunStep(node: "approval", tool: "x", status: "rejected")) == "You rejected x"
    check runStepWhy(RunStep(node: "approval", tool: "x", status: "refused", reason: "not_configured")) ==
      "You approved x, but it was refused before it ran (not configured)"
    check runStepWhy(run.later[0].steps[1]) == "proxmox_guest_start succeeded"
    check runStepWhy(RunStep(node: "tool", tool: "x", status: "outcome_unknown", errorType: "mcp_call_unconfirmed")) ==
      "x: outcome unknown (mcp call unconfirmed)"
    check runStepWhy(RunStep(node: "synthesis", outcome: "conversation")) == "Answered directly, without a tool"
    check runStepWhy(run.steps[9]) == "Put the answer together"
    check runStepWhy(RunStep(node: "tool", tool: "x", open: true)) == "Still working"

  test "a model call inside a step is named as one":
    check runStepLabel(run.steps[6]) == "Model call" and runStepLabel(run.steps[5]) == "Specialist"
    check runStepLabel(run.steps[3]) == "Hub routing"

  test "tokens cover every part, and an estimate says so":
    check runTraceTokens(run) == (3000, 180)
    check runTraceTokenLabel(run) == "tokens in about 3000, out 180"

  test "the facts of a step are only what was recorded":
    let facts = runStepFacts(run.steps[3])
    check ("Model", "cc/claude-sonnet-5-5") in facts and ("Provider", "anthropic") in facts
    check ("Tokens in", "2100") in facts and ("Tokens out", "180") in facts
    check ("Took", "1.50 s") in facts and ("First token after", "400 ms") in facts
    check facts.allIt(it[1].len > 0) and facts.allIt(it[0] != "Tool")
    let estimate = runStepFacts(run.steps[6])
    check ("Tokens in", "900 (estimate)") in estimate and ("Tokens out", "not reported") in estimate

suite "the drawing":
  test "a bar covers the time its step took; an open step reaches the end":
    check runLength(run.steps, run.durationMs) == 4000.0
    check runBar(run.steps[3], 4000.0) == (0.075, 37.5)
    check runBar(RunStep(startedMs: 1000.0, open: true), 4000.0) == (25.0, 75.0)
    check runBar(RunStep(startedMs: 1000.0), 4000.0) == (25.0, 0.0)
    check runBar(RunStep(startedMs: 9000.0, durationMs: some(9000.0)), 4000.0) == (100.0, 0.0)
    check runBar(RunStep(startedMs: 1.0, durationMs: some(1.0)), 0.0) == (0.0, 0.0)
    check runLength(@[RunStep(startedMs: 10.0, durationMs: some(30.0))], 5.0) == 40.0

  test "every node has its own place inside the canvas":
    for index, node in runGraphNodes:
      let box = nodeBox(node)
      check box.width > 0
      check box.x >= 0 and box.x + box.width <= graphWidth and box.y >= 0 and box.y + nodeHeight <= graphHeight
      for other in runGraphNodes[index + 1 .. ^1]:
        let there = nodeBox(other)
        check box.x + box.width <= there.x or there.x + there.width <= box.x or
          box.y + nodeHeight <= there.y or there.y + nodeHeight <= box.y
    check nodeBox("nowhere").width == 0

  test "an edge the drawing has no lane for is still drawn, inside the canvas":
    let edge = RunEdge(source: "selector", target: "gateway")
    check edgePath(edge).startsWith("M") and arrowPath(edge).endsWith("Z") and "-" notin edgePath(edge)
    # A step never leads back up.
    check edgePath(RunEdge(source: "answer", target: "request")) == ""

  test "every edge runs down the page and ends in an arrow; an unknown one is not drawn":
    for (source, target) in [("request", "calculator"), ("request", "router"), ("calculator", "answer"),
                             ("router", "repair"), ("repair", "target_resolution"), ("repair", "answer"),
                             ("gateway", "approval"), ("approval", "tool"), ("approval", "answer"),
                             ("gateway", "synthesis"), ("tool", "synthesis"), ("synthesis", "answer")]:
      let edge = RunEdge(source: source, target: target)
      check edgePath(edge).startsWith("M") and arrowPath(edge).startsWith("M") and arrowPath(edge).endsWith("Z")
      check nodeBox(source).y < nodeBox(target).y
    check edgePath(RunEdge(source: "router", target: "nowhere")) == ""
    check arrowPath(RunEdge(source: "nowhere", target: "router")) == ""
