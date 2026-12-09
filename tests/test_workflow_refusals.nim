import std/[json, unittest]
import ../src/api/workflow_errors

# The workflow API's refusal sentences (owner decision 8 Dec 2026: only chains Janus can run are saved). The editor
# shows Phoenix's fixed sentence for a refusal the owner can fix, and asks for a retry when the check was unavailable.

suite "workflow refusals":
  test "a workflow Janus cannot run shows the server's fixed reason":
    let body = $(%*{"error": "workflow_not_runnable", "reason": "workflow_dependency_not_supported",
                    "message": "This step can't wait for that one: Janus runs it only after a step it is declared to follow.",
                    "retryable": false})
    check workflowError(422, body) ==
      "This step can't wait for that one: Janus runs it only after a step it is declared to follow."

  test "a refusal without its sentence still says the workflow cannot run":
    check workflowError(422, $(%*{"error": "workflow_not_runnable"})) ==
      "Janus can't run this workflow as it is. Check each step and its dependency."
    check workflowError(422, $(%*{"error": "workflow_not_runnable", "message": 7})) ==
      "Janus can't run this workflow as it is. Check each step and its dependency."

  test "an overlong server sentence is not shown":
    var long = ""
    for i in 0 ..< 301: long.add 'x'
    check workflowError(422, $(%*{"error": "workflow_not_runnable", "message": long})) ==
      "Janus can't run this workflow as it is. Check each step and its dependency."

  test "an unavailable check asks for a retry and says nothing was saved":
    check workflowError(503, $(%*{"error": "workflow_check_unavailable", "retryable": true})) ==
      "Janus could not check that this workflow can run, so it was not saved. Try again in a moment."

  test "the existing refusals keep their sentences":
    check workflowError(409, $(%*{"error": "workflow_version_conflict"})) ==
      "This workflow changed since you opened it. Reload it, then save or run again."
    check workflowError(500, "not json") ==
      "The workflow could not be confirmed (HTTP 500). Reload before trying again."
