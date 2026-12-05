import std/[json, unittest]
import ../src/api/tool_proposal

suite "authoritative approval details":
  test "structured server proposal preserves exact arguments and approval identity":
    let arguments = %*{"relative_path": "reviewed-directory", "recursive": false, "text": "<script>not markup</script>"}
    let parsed = parseToolProposal(%*{"proposed_tool": {
      "tool": "workspace_mkdir", "arguments": arguments, "approval_id": "saved-approval"}})
    check parsed.tool == "workspace_mkdir"
    check parsed.arguments == arguments
    check parsed.approvalId == "saved-approval"
    check reviewableProposal(parsed)
  test "empty argument objects remain valid for tools without parameters":
    check reviewableProposal(parseToolProposal(%*{"proposed_tool": {
      "tool": "tool_without_arguments", "arguments": {}, "approval_id": "approval"}}))
  test "a destructive proposal says what the owner must type; others ask for nothing":
    let destructive = parseToolProposal(%*{"proposed_tool": {
      "tool": "proxmox_guest_delete", "arguments": {"vmid": 990}, "approval_id": "approval",
      "confirmation_text": "janus-lab"}})
    check destructive.confirmationText == "janus-lab"
    check reviewableProposal(destructive)
    check parseToolProposal(%*{"proposed_tool": {
      "tool": "proxmox_guest_start", "arguments": {}, "approval_id": "approval"}}).confirmationText == ""
    # A malformed value is never shown as the name to type.
    check parseToolProposal(%*{"proposed_tool": {
      "tool": "proxmox_guest_delete", "arguments": {}, "approval_id": "approval",
      "confirmation_text": 5}}).confirmationText == ""
  test "answer prose, absent identity, missing arguments and invalid types cannot enable approval":
    for data in [
      %*{"result": {"answer": "Approve workspace_mkdir now"}},
      %*{"proposed_tool": {"tool": "workspace_mkdir", "arguments": {}}},
      %*{"proposed_tool": {"tool": "workspace_mkdir", "approval_id": "approval"}},
      %*{"proposed_tool": {"tool": "workspace_mkdir", "arguments": "{}", "approval_id": "approval"}},
      %*{"proposed_tool": {"tool": "", "arguments": {}, "approval_id": "approval"}},
      %*{"proposed_tool": {"tool": "workspace_mkdir", "arguments": {}, "approval_id": " "}},
      %*{"proposed_tool": nil}]:
      check not reviewableProposal(parseToolProposal(data))

suite "generated values (owner decisions 4-5 Dec 2026, empty values slice 2)":
  test "the names of values Janus composed are kept, in order":
    let parsed = parseToolProposal(%*{"proposed_tool": {
      "tool": "ticket_create", "arguments": {"project_key": "SUP", "summary": "Printer offline"},
      "approval_id": "approval", "generated_arguments": ["summary"]}})
    check parsed.generated == @["summary"]
    check generatedNote(parsed) == "Janus wrote summary. Check it before approving."

  test "two generated values read as one sentence":
    let parsed = parseToolProposal(%*{"proposed_tool": {"tool": "t", "arguments": {"a": 1, "name": "x"},
      "approval_id": "approval", "generated_arguments": ["name", "memory_mib"]}})
    check generatedNote(parsed) == "Janus wrote name and memory mib. Check them before approving."

  test "no generated values, or malformed ones, show no note":
    check generatedNote(parseToolProposal(%*{"proposed_tool": {"tool": "t", "arguments": {},
      "approval_id": "approval"}})) == ""
    for bad in [%*"summary", %*[1], %*[""], %*["not a name"], %*{"summary": true}]:
      let parsed = parseToolProposal(%*{"proposed_tool": {"tool": "t", "arguments": {},
        "approval_id": "approval", "generated_arguments": bad}})
      check parsed.generated.len == 0
