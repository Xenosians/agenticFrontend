import std/[json, options, unittest]
import ../src/app/run_graph

const job = "0123456789abcdef0123456789abcdef"

# The traces as the AI sends them through Phoenix (services/run_graph.py read_traces()).
let answer = %*{
  "enabled": true,
  "traces": [
    {"schema": "janus-run-trace.v1", "job_id": job, "attempt": 1, "status": "success",
     "started_at": "2026-12-22T04:00:00Z", "duration_ms": 5321.5, "truncated": false,
     "spans": [
       {"node": "selector", "started_ms": 1.0, "duration_ms": nil, "candidates": 2, "capabilities": 3,
        "confidence": 0.82, "fallback": false, "reason": "matched"},
       {"node": "router", "started_ms": 2.0, "duration_ms": 1500.0, "stage": "semantic_routing",
        "model": "cc/claude-sonnet-5-5", "input_tokens": 2100, "output_tokens": 180, "first_token_ms": 400.0},
       {"node": "specialist", "started_ms": 1600.0, "agent": "proxmox-specialist", "tool": "proxmox_guest_status"},
       {"node": "semantic_guard", "started_ms": 1700.0, "tool": "proxmox_guest_status", "status": "allowed",
        "decision": "allowed_exact"},
       {"node": "gateway", "started_ms": 1800.0, "tool": "proxmox_guest_status", "status": "completed",
        "approval_required": false},
       {"node": "synthesis", "started_ms": 2000.0, "duration_ms": 900.0, "input_tokens": 1000, "output_tokens": 120},
       {"node": "answer", "started_ms": 3000.0, "status": "success"},
       {"node": "<script>", "started_ms": 1.0},
       "not a span"]},
    {"schema": "janus-run-trace.v1", "job_id": "../escape", "spans": []},
    {"schema": "other", "job_id": job},
    "not a trace"]}

suite "run graph":
  test "known traces and steps are read; unknown shapes are left out":
    let read = parseRunGraph(answer)
    check read.enabled
    check read.traces.len == 1
    let trace = read.traces[0]
    check trace.jobId == job and trace.attempt == 1 and trace.status == "success"
    check trace.steps.len == 7
    check trace.steps[1].model == "cc/claude-sonnet-5-5" and trace.steps[1].inputTokens == some(2100)
    check trace.steps[1].durationMs == some(1500.0) and trace.steps[0].durationMs.isNone

  test "each step says why in one plain sentence from its own fields":
    let steps = parseRunGraph(answer).traces[0].steps
    check runStepWhy(steps[0]) == "2 candidate specialists, 3 capabilities offered"
    check runStepWhy(steps[2]) == "proxmox-specialist proposed proxmox_guest_status"
    check runStepWhy(steps[3]) == "Allowed proxmox_guest_status (allowed exact)"
    check runStepWhy(steps[4]) == "proxmox_guest_status: completed"
    check runStepWhy(steps[6]) == "Finished: success"
    check runNodeLabel("semantic_guard") == "Intent check"

  test "an approval and a refusal read as such":
    let gate = RunStep(node: "gateway", tool: "proxmox_guest_start", approvalRequired: true)
    check runStepWhy(gate) == "proxmox_guest_start needs the owner's approval"
    let refused = RunStep(node: "semantic_guard", tool: "reset_password", status: "denied", decision: "target_drift")
    check runStepWhy(refused) == "Refused reset_password (target drift)"
    check runStepWhy(RunStep(node: "selector", fallback: true)) == "No confident match; the full catalog was offered"

  test "tokens add up over the model steps":
    check runTraceTokens(parseRunGraph(answer).traces[0]) == (3100, 300)

  test "a total with no recorded value reads as not recorded, never as 0":
    # External models report no generated tokens: the sum of unknowns is unknown.
    let trace = RunTrace(steps: @[RunStep(node: "router", inputTokens: some(900)),
                                  RunStep(node: "synthesis", inputTokens: some(100))])
    check runTraceTokenLabel(trace) == "tokens in 1000, out not recorded"
    check runTraceTokenLabel(parseRunGraph(answer).traces[0]) == "tokens in 3100, out 300"
    check runTraceTokenLabel(RunTrace()) == "tokens not recorded"
    check runStepWhy(RunStep(node: "selector", candidates: some(1), capabilities: some(1))) ==
      "1 candidate specialist, 1 capability offered"

  test "tracing off, or a body in another shape":
    check not parseRunGraph(%*{"enabled": false, "traces": []}).enabled
    check parseRunGraph(%*{"enabled": true}).traces.len == 0
    expect ValueError:
      discard parseRunGraph(%*["no"])

  test "only a 32-hex job id is a job id":
    check isJobId(job)
    check not isJobId("0123456789ABCDEF0123456789ABCDEF") and not isJobId("../x") and not isJobId("")
