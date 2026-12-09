import std/json

# The sentence the workflow editor shows for a refused workflow request (no runtime configuration, so it is
# unit-tested on its own). Phoenix's own fixed sentence is shown for a workflow Janus cannot run (owner decision
# 8 Dec 2026: only chains Janus can run are saved); every other refusal maps to a sentence written here.

const notRunnable* = "Janus can't run this workflow as it is. Check each step and its dependency."
const maxServerSentence = 300

proc refusal(body: string): JsonNode =
  try:
    let data = parseJson(body)
    if data.kind == JObject: return data
  except:
    discard
  newJObject()

proc text(data: JsonNode, key: string): string =
  if data.hasKey(key) and data[key].kind == JString: data[key].getStr else: ""

proc workflowError*(status: int, body: string): string =
  let data = refusal(body)
  case text(data, "error")
  of "workflow_not_runnable":
    let sentence = text(data, "message")
    if sentence.len in 1 .. maxServerSentence: sentence else: notRunnable
  of "workflow_check_unavailable":
    "Janus could not check that this workflow can run, so it was not saved. Try again in a moment."
  of "workflow_version_conflict": "This workflow changed since you opened it. Reload it, then save or run again."
  of "invalid_workflow": "The servers refused this workflow. Check each step's targets and its dependency."
  of "workflow_not_found": "This workflow no longer exists."
  of "submission_conflict": "This run identity already belongs to a different request. Start a new run."
  of "csrf_failed": "Your session check expired. Reload the page and try again."
  else: "The workflow could not be confirmed (HTTP " & $status & "). Reload before trying again."
