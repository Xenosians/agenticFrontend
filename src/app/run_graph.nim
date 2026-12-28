## The run graph: what Janus did for one request and why, step by step (owner, 22 and 28 Dec 2026). Read from
##   GET /api/v1/run-graph                         -> {"schema": "janus-run-graph.v1", "edges": [...], ...}
##   GET /api/v1/run-graph/traces?job_id=&limit=   -> {"enabled": bool, "traces": [janus-run-trace.v1, ...]}
## A trace holds only names, counts, durations, statuses and reason codes (the AI's allowlist); parsing keeps the
## known nodes and fields and drops anything else, so an unknown shape shows less, never something unexpected.
import std/[json, options, strutils, tables]
import operations_snapshot

const
  runGraphNodes* = ["request", "calculator", "selector", "router", "repair", "target_resolution", "specialist",
    "semantic_guard", "gateway", "approval", "tool", "synthesis", "answer"]
  refusedStatuses = ["denied", "refused"]
  failedStatuses = ["error", "partial_error", "failed", "outcome_unknown", "unresolved", "conflict", "incomplete",
    "rate_limited", "not_found", "unsupported", "unknown"]

type
  RunStep* = object
    node*, stage*, model*, provider*, agent*, tool*, status*, decision*, reason*, outcome*, errorType*: string
    spanId*, parentId*: string
    startedMs*: float
    durationMs*, firstTokenMs*, queueMs*: Option[float]
    inputTokens*, outputTokens*, candidates*, capabilities*: Option[int]
    approvalRequired*, fallback*, estimated*, open*: bool
    depth*: int  ## how many steps it ran inside
    inner*: bool  ## a model call inside its own node's step

  RunEdge* = object
    source*, target*: string

  RunPart* = object
    ## The owner's later decision on a proposed change, and what that ran.
    parentId*, status*, startedAt*: string
    durationMs*: float
    steps*: seq[RunStep]

  RunTrace* = object
    jobId*, traceId*, status*, startedAt*: string
    attempt*: int
    durationMs*: float
    truncated*: bool
    steps*: seq[RunStep]
    edges*: seq[RunEdge]  ## the graph edges this run took
    later*: seq[RunPart]

  RunGraphRead* = object
    enabled*: bool
    traces*: seq[RunTrace]

  RunGraphPage* = object
    ## The Run graph dashboard.
    runs*: RunGraphRead
    edges*: seq[RunEdge]  ## every way a run can go
    loading*, loaded*, exporting*: bool
    error*: string
    chosen*, node*, step*: string  ## the run, the graph node and the step the owner opened

  RunNodeState* = enum
    rnIdle = "idle", rnSkipped = "skipped", rnUsed = "used", rnWaiting = "waiting", rnRejected = "rejected",
    rnRefused = "refused", rnFailed = "failed", rnRunning = "running"

  RunNodeUse* = object
    state*: RunNodeState
    steps*: int
    durationMs*: Option[float]

proc str(row: JsonNode, key: string): string =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JString: row[key].getStr.strip() else: ""

proc num(row: JsonNode, key: string): Option[float] =
  if row.kind == JObject and row.hasKey(key) and row[key].kind in {JInt, JFloat}:
    let value = row[key].getFloat
    if value >= 0: return some(value)
  none(float)

proc count(row: JsonNode, key: string): Option[int] =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JInt and row[key].getInt >= 0:
    some(row[key].getInt)
  else: none(int)

proc flag(row: JsonNode, key: string): bool =
  row.kind == JObject and row.hasKey(key) and row[key].kind == JBool and row[key].getBool

iterator items(row: JsonNode, key: string): JsonNode =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JArray:
    for item in row[key]: yield item

proc isJobId*(value: string): bool =
  value.len == 32 and value.allCharsInSet({'0'..'9', 'a'..'f'})

proc parseSteps(row: JsonNode): seq[RunStep] =
  var places = initTable[string, int]()
  for span in items(row, "spans"):
    let node = str(span, "node")
    if node notin runGraphNodes: continue
    var step = RunStep(node: node, stage: str(span, "stage"), model: str(span, "model"),
      provider: str(span, "provider"), agent: str(span, "agent"), tool: str(span, "tool"),
      status: str(span, "status"), decision: str(span, "decision"), reason: str(span, "reason"),
      outcome: str(span, "outcome"), errorType: str(span, "error_type"), spanId: str(span, "span_id"),
      parentId: str(span, "parent_id"), startedMs: num(span, "started_ms").get(0.0),
      durationMs: num(span, "duration_ms"), firstTokenMs: num(span, "first_token_ms"),
      queueMs: num(span, "queue_ms"), inputTokens: count(span, "input_tokens"),
      outputTokens: count(span, "output_tokens"), candidates: count(span, "candidates"),
      capabilities: count(span, "capabilities"), approvalRequired: flag(span, "approval_required"),
      fallback: flag(span, "fallback"), estimated: flag(span, "estimated"), open: flag(span, "open"))
    # Steps are listed in the order they started, so the one a step ran inside comes first.
    if step.parentId.len > 0 and step.parentId in places:
      let parent = result[places[step.parentId]]
      step.depth = parent.depth + 1
      step.inner = parent.node == node
    if step.spanId.len > 0: places[step.spanId] = result.len
    result.add step

proc edgesOf(body: JsonNode): seq[RunEdge] =
  for row in items(body, "edges"):
    let edge = RunEdge(source: str(row, "source"), target: str(row, "target"))
    if edge.source in runGraphNodes and edge.target in runGraphNodes: result.add edge

proc parseRunEdges*(body: JsonNode): seq[RunEdge] =
  ## Every edge a run can take.
  if str(body, "schema") != "janus-run-graph.v1":
    raise newException(ValueError, "The server answered with an unexpected run graph.")
  edgesOf(body)

proc parseRunGraph*(body: JsonNode): RunGraphRead =
  if body.kind != JObject:
    raise newException(ValueError, "The server answered with an unexpected run graph.")
  result.enabled = flag(body, "enabled")
  for row in items(body, "traces"):
    if str(row, "schema") != "janus-run-trace.v1" or not isJobId(str(row, "job_id")): continue
    var trace = RunTrace(jobId: str(row, "job_id"), traceId: str(row, "trace_id"), status: str(row, "status"),
      startedAt: str(row, "started_at"), attempt: count(row, "attempt").get(0),
      durationMs: num(row, "duration_ms").get(0.0), truncated: flag(row, "truncated"), steps: parseSteps(row),
      edges: edgesOf(row))
    for part in items(row, "continuations"):
      if str(part, "schema") != "janus-run-trace-continuation.v1": continue
      trace.later.add RunPart(parentId: str(part, "parent_span_id"), status: str(part, "status"),
        startedAt: str(part, "started_at"), durationMs: num(part, "duration_ms").get(0.0), steps: parseSteps(part))
    result.traces.add(trace)

proc runKey*(trace: RunTrace): string =
  if trace.traceId.len > 0: trace.traceId else: trace.jobId & "-" & $trace.attempt

iterator allSteps*(trace: RunTrace): RunStep =
  ## The run's own steps, then those of the owner's later decisions.
  for step in trace.steps: yield step
  for part in trace.later:
    for step in part.steps: yield step

proc runNodeLabel*(node: string): string =
  case node
  of "request": "Request"
  of "calculator": "Exact calculation"
  of "selector": "Candidate selection"
  of "router": "Hub routing"
  of "repair": "Routing repair"
  of "target_resolution": "Target lookup"
  of "specialist": "Specialist"
  of "semantic_guard": "Intent check"
  of "gateway": "Tool gateway"
  of "approval": "Approval"
  of "tool": "Tool"
  of "synthesis": "Answer writing"
  of "answer": "Answer"
  else: "Step"

proc runNodeAbout*(node: string): string =
  ## What a node is for.
  case node
  of "request": "Your message reaches Janus."
  of "calculator": "Exact arithmetic is answered here, without a model."
  of "selector": "Finds the specialists and tools that fit the request."
  of "router": "The hub model plans which specialists to use."
  of "repair": "If the plan breaks a rule, the model gets one chance to correct it."
  of "target_resolution": "Looks up the machines you named in your own inventory."
  of "specialist": "A specialist model proposes one action."
  of "semantic_guard": "Checks the proposed action against what you asked for."
  of "gateway": "Applies the rules: run the action, ask you first, or refuse it."
  of "approval": "You approve or reject the exact change."
  of "tool": "The action runs on the real system."
  of "synthesis": "Writes the answer from the tools' own results."
  of "answer": "The result goes back to your chat."
  else: ""

proc plural(count: int, one, many: string): string =
  $count & " " & (if count == 1: one else: many)

proc words(value: string): string = value.replace("_", " ")

proc runStepLabel*(step: RunStep): string =
  if step.inner and step.model.len > 0: "Model call" else: runNodeLabel(step.node)

proc modelWhy(step: RunStep, answered: string): string =
  if step.outcome.len == 0 or step.outcome == "success": answered
  else: "The model did not answer (" & words(step.outcome) & ")"

proc runStepWhy*(step: RunStep): string =
  ## One plain sentence saying what the step decided, from its recorded fields only.
  if step.open: return "Still working"
  case step.node
  of "request": "Your message reached Janus"
  of "calculator":
    if step.outcome == "not_a_calculation": "Not an exact calculation"
    elif step.outcome.len > 0: "Calculated exactly, without a model"
    else: ""
  of "selector":
    if step.fallback: "No confident match; the full catalog was offered"
    elif step.candidates.isSome:
      plural(step.candidates.get, "candidate specialist", "candidate specialists") & ", " &
        plural(step.capabilities.get(0), "capability", "capabilities") & " offered"
    else: "Candidates selected"
  of "router":
    if step.outcome == "reviewed_workflow": "A reviewed workflow brought its own plan"
    else: modelWhy(step, "Planned the work")
  of "repair":
    if step.model.len > 0: modelWhy(step, "Wrote a corrected plan")
    else:
      (case step.reason
       of "required_value_unbound": "The plan left out a value it needed"
       of "question_not_needed": "The plan asked a question it did not need"
       else: "The plan broke a rule") & "; one repair was allowed"
  of "target_resolution":
    case step.outcome
    of "resolved": "Found the target you named"
    of "ambiguous": "More than one target matched"
    of "not_found": "No target matched the name"
    of "unavailable": "The targets could not be read"
    of "not_needed": "No target to look up"
    else: words(step.outcome)
  of "specialist":
    let agent = if step.agent.len > 0: step.agent else: "A specialist"
    if step.model.len > 0: modelWhy(step, "Decided what to do")
    elif step.tool.len > 0: agent & " proposed " & step.tool
    elif step.status == "clarification_required": agent & " asked a question"
    else: agent & " used no tool"
  of "semantic_guard":
    (if step.status == "allowed": "Allowed " else: "Refused ") & step.tool &
      (if step.decision.len > 0: " (" & words(step.decision) & ")" else: "")
  of "gateway":
    if step.approvalRequired: step.tool & " needs the owner's approval"
    else: step.tool & ": " & (if step.status.len > 0: words(step.status) else: "checked")
  of "approval":
    case step.status
    of "approved": "You approved " & step.tool
    of "rejected": "You rejected " & step.tool
    else:
      "You approved " & step.tool & ", but it was refused before it ran" &
        (if step.reason.len > 0: " (" & words(step.reason) & ")" else: "")
  of "tool":
    if step.status == "success": step.tool & " succeeded"
    else:
      step.tool & ": " & (if step.status.len > 0: words(step.status) else: "no result recorded") &
        (if step.errorType.len > 0: " (" & words(step.errorType) & ")" else: "")
  of "synthesis":
    if step.outcome == "conversation": "Answered directly, without a tool"
    elif step.model.len > 0: modelWhy(step, "Wrote the answer")
    else: "Put the answer together"
  of "answer": "Finished: " & (if step.status.len > 0: words(step.status) else: "unknown")
  else: words(step.outcome)

proc runStepState*(step: RunStep): RunNodeState =
  if step.open: rnRunning
  elif step.outcome in ["not_a_calculation", "not_needed"]: rnSkipped
  elif step.status == "rejected": rnRejected
  elif step.status in refusedStatuses: rnRefused
  elif step.errorType.len > 0 or step.status in failedStatuses or
      (step.model.len > 0 and step.outcome.len > 0 and step.outcome != "success"): rnFailed
  else: rnUsed

proc runPending*(trace: RunTrace): int =
  ## How many proposed changes have no recorded decision.
  for step in trace.steps:
    if step.node != "gateway" or not step.approvalRequired: continue
    var decided = false
    for part in trace.later: decided = decided or part.parentId == step.spanId
    if not decided: inc result

proc latestStatus(trace: RunTrace): string =
  ## A decision made later speaks for the run, unless another proposed change still has none.
  if trace.later.len > 0 and runPending(trace) == 0: trace.later[^1].status else: trace.status

proc runState*(trace: RunTrace): RunNodeState =
  let status = latestStatus(trace)
  if status == "running": rnRunning
  elif status == "approval_required": rnWaiting
  elif status == "rejected": rnRejected
  elif status in refusedStatuses: rnRefused
  elif status in failedStatuses: rnFailed
  else: rnUsed

proc runStatusText*(trace: RunTrace): string =
  let status = latestStatus(trace)
  case status
  of "success", "succeeded", "completed": "Completed"
  of "approval_required": "Asked for approval"
  of "clarification_required": "Asked a question"
  of "denied", "refused": "Refused"
  of "error", "failed": "Failed"
  of "", "unknown": "Unknown"
  else: capitalizeAscii(words(status))

proc runTitle*(trace: RunTrace): string =
  ## What the run used, in the words its steps recorded; the request's own text is never kept.
  var tools: seq[string]
  var calculated, direct = false
  for step in allSteps(trace):
    if step.tool.len > 0 and step.tool notin tools: tools.add step.tool
    calculated = calculated or (step.node == "calculator" and step.outcome notin ["", "not_a_calculation"])
    direct = direct or (step.node == "synthesis" and step.outcome == "conversation")
  if tools.len > 2: tools[0] & ", " & tools[1] & " and " & $(tools.len - 2) & " more"
  elif tools.len > 0: tools.join(" and ")
  elif calculated: "Exact calculation"
  elif direct: "Answered directly"
  elif runState(trace) == rnRunning: "Working on it"
  else: "No tool used"

proc runNodeUse*(trace: RunTrace, node: string): RunNodeUse =
  ## What a run did at one node. A model call inside the node's own step is part of that step.
  var own, calls: int
  var lastCall = rnIdle
  for step in allSteps(trace):
    if step.node != node: continue
    if step.durationMs.isSome and not step.inner:
      result.durationMs = some(result.durationMs.get(0.0) + step.durationMs.get)
    if step.model.len == 0:
      inc own
      result.state = max(result.state, runStepState(step))
    elif not step.inner:
      inc calls
      lastCall = runStepState(step)  # A failed call that was tried again does not count against the node.
  result.steps = if own > 0: own else: calls
  result.state = max(result.state, lastCall)
  if node == "approval" and runPending(trace) > 0: result.state = max(result.state, rnWaiting)

proc runNodeText*(use: RunNodeUse): string =
  case use.state
  of rnIdle: "Not used"
  of rnSkipped: "Not needed"
  of rnWaiting: "No decision"
  of rnRejected: "Rejected"
  of rnRefused: "Refused"
  of rnFailed: "Failed"
  of rnRunning: "Working"
  of rnUsed:
    let time = if use.durationMs.isSome: durationLabel(use.durationMs) else: "Done"
    if use.steps > 1: $use.steps & " steps · " & time else: time

proc runTraceTokens*(trace: RunTrace): (int, int) =
  ## Total input and output tokens over the run's model calls.
  for step in allSteps(trace):
    result[0] += step.inputTokens.get(0)
    result[1] += step.outputTokens.get(0)

proc runTraceTokenLabel*(trace: RunTrace): string =
  ## "tokens in N, out M"; a side no step recorded reads "not recorded", never 0 (some providers report no counts).
  var anyIn, anyOut, estimated = false
  for step in allSteps(trace):
    anyIn = anyIn or step.inputTokens.isSome
    anyOut = anyOut or step.outputTokens.isSome
    estimated = estimated or (step.estimated and step.inputTokens.isSome)
  if not anyIn and not anyOut: return "tokens not recorded"
  let (inputTokens, outputTokens) = runTraceTokens(trace)
  "tokens in " & (if anyIn: (if estimated: "about " else: "") & $inputTokens else: "not recorded") & ", out " &
    (if anyOut: $outputTokens else: "not recorded")

proc runStepFacts*(step: RunStep): seq[(string, string)] =
  ## Everything the step recorded, as name and value.
  proc add(facts: var seq[(string, string)], name, value: string) =
    if value.len > 0: facts.add (name, value)
  result.add("Specialist", step.agent)
  result.add("Tool", step.tool)
  result.add("Model", step.model)
  result.add("Provider", step.provider)
  if step.model.len > 0:
    result.add("Tokens in", (if step.inputTokens.isNone: "not reported"
                             else: $step.inputTokens.get & (if step.estimated: " (estimate)" else: "")))
    result.add("Tokens out", (if step.outputTokens.isNone: "not reported" else: $step.outputTokens.get))
  if step.durationMs.isSome: result.add("Took", durationLabel(step.durationMs))
  if step.firstTokenMs.isSome: result.add("First token after", durationLabel(step.firstTokenMs))
  if step.queueMs.get(0.0) > 0: result.add("Waited for the model", durationLabel(step.queueMs))
  result.add("Result", words(if step.status.len > 0: step.status else: step.outcome))
  result.add("Check", words(step.decision))
  result.add("Reason", words(step.reason))
  result.add("Error", words(step.errorType))
