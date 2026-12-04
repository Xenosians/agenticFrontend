## Saving a model connection (owner report 4 Dec 2026): the form names what is missing before it sends, and a
## refusal from the server is shown at the field it names, with the server's message.
import std/[json, strutils, unittest]
import ../src/api/connection_check

suite "model connection check before saving":
  test "a harness model without provider/ is named at the model field with an example":
    let problem = modelConnectionProblem("OpenCode", "opencode", "iceman-contributor-free", "")
    check problem.field == "model"
    check "provider/model" in problem.message
    check "openrouter/openrouter/free" in problem.message

  test "a complete harness model passes":
    check modelConnectionProblem("OpenCode", "opencode", "openrouter/openrouter/free", "").field == ""
    check modelConnectionProblem("Pi", "pi", "groq/openai/gpt-oss-120b", "").field == ""

  test "name, model and URL are each named when missing":
    check modelConnectionProblem("", "http", "m", "https://x.example/v1").field == "name"
    check modelConnectionProblem("A", "http", "  ", "https://x.example/v1").field == "model"
    check modelConnectionProblem("A", "http", "m", "").field == "url"
    check modelConnectionProblem("A", "http", "m", "ftp://x.example").field == "url"

  test "an HTTP URL with a password, query or fragment is named":
    for url in ["https://user:pw@x.example/v1", "https://x.example/v1?key=1", "https://x.example/v1#a"]:
      let problem = modelConnectionProblem("A", "http", "m", url)
      check problem.field == "url"
      check "pw" notin problem.message

  test "a local model needs only a name and a chosen model":
    check modelConnectionProblem("Local", "local", "qwen2.5-0.5b", "").field == ""

suite "refusals from the server":
  test "a refusal with a field names that field and keeps the message":
    let body = $(%*{"error": "extension_request_rejected", "detail": {"code": "model_harness_identifier",
      "field": "model", "message": "OpenCode and Pi need the model as provider/model."}})
    let refusal = parseRefusal(body)
    check refusal.field == "model"
    check refusal.code == "model_harness_identifier"
    check refusal.message == "OpenCode and Pi need the model as provider/model."

  test "an older server without a field still shows its message":
    let refusal = parseRefusal($(%*{"detail": {"code": "skill_name", "message": "The skill name must be ..."}}))
    check refusal.field == ""
    check refusal.message == "The skill name must be ..."

  test "an unexpected body gives a plain message, never raw text":
    for body in ["", "<html>oops</html>", "{\"detail\": 5}", "[1,2]"]:
      let refusal = parseRefusal(body)
      check refusal.field == ""
      check refusal.message == "The server refused this change. Check the fields and try again."

  test "an unknown field name from the server is not trusted":
    let body = $(%*{"detail": {"code": "x", "field": "<script>", "message": "m"}})
    check parseRefusal(body).field == ""
