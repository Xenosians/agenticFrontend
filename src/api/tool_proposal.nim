import std/[json, strutils]
import ../app/types

proc parseToolProposal*(data: JsonNode): ToolProposal =
  ## Accept only the server's structured proposal. Prose and saved history
  ## cannot manufacture action details or an approval identity.
  if data.isNil or data.kind != JObject or not data.hasKey("proposed_tool"):
    return
  let proposal = data["proposed_tool"]
  if proposal.kind != JObject:
    return
  if not proposal.hasKey("tool") or proposal["tool"].kind != JString or
      not proposal.hasKey("arguments") or proposal["arguments"].kind != JObject:
    return
  result.tool = proposal["tool"].getStr()
  result.arguments = proposal["arguments"]
  if proposal.hasKey("approval_id") and proposal["approval_id"].kind == JString:
    result.approvalId = proposal["approval_id"].getStr()
  # A destructive action names the exact text to type; the approval authority checks it.
  if proposal.hasKey("confirmation_text") and proposal["confirmation_text"].kind == JString:
    result.confirmationText = proposal["confirmation_text"].getStr()
  # Values Janus composed (owner decisions 4-5 Dec 2026): only plain argument names are kept.
  if proposal.hasKey("generated_arguments") and proposal["generated_arguments"].kind == JArray:
    for item in proposal["generated_arguments"]:
      if item.kind == JString and item.getStr().len in 1 .. 150 and
          item.getStr()[0] in {'a' .. 'z', 'A' .. 'Z', '_'} and
          item.getStr().allCharsInSet({'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'}) and
          item.getStr() notin result.generated:
        result.generated.add(item.getStr())

proc generatedNote*(proposal: ToolProposal): string =
  ## One sentence naming the values Janus wrote, or "" when the owner wrote them all.
  if proposal.generated.len == 0: return ""
  var names: seq[string]
  for name in proposal.generated: names.add(name.replace("_", " "))
  let listed = if names.len == 1: names[0]
               else: names[0 ..< names.high].join(", ") & " and " & names[^1]
  "Janus wrote " & listed & ". Check " & (if names.len == 1: "it" else: "them") & " before approving."

proc reviewableProposal*(proposal: ToolProposal): bool =
  proposal.tool.strip().len > 0 and proposal.approvalId.strip().len > 0 and
    not proposal.arguments.isNil and proposal.arguments.kind == JObject
