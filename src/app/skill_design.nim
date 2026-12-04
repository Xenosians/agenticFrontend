## The skill designer (owner decision 4 Dec 2026, verbatim choice: "A full-width skill designer: fields for name,
## description, triggers, always-on and guidance, checked live with the same rules the AI applies, plus a live
## SKILL.md preview; raw edit/upload kept under 'Advanced'").
##
## Evidence: 4 of the owner's 5 skill saves on 4 Dec 14:23-14:24 were refused; the raw editor needed hand-written
## YAML. The rules here mirror services/extensions/skills.py (parse_skill); the AI service checks again and stays
## authoritative (the full credential scan runs there).
import std/[strutils]

const
  MaxDescription* = 300
  MaxGuidance* = 4_000
  MaxTriggers* = 10
  MaxTriggerCharacters* = 60

type
  SkillDraft* = object
    name*, description*, triggers*, guidance*: string
    always*: bool
    parsed*: bool  ## a saved file read back into fields; false keeps it for the raw editor

  SkillProblem* = object
    field*, message*: string

proc yamlText(value: string): string =
  ## Plain when YAML reads it back unchanged, else double-quoted with escapes.
  let plain = value.len > 0 and value[0] notin {'"', '\'', '[', '{', '&', '*', '!', '|', '>', '%', '@', '`', '-',
                                                '?', ':', '#', ' '} and
              ": " notin value and " #" notin value and not value.endsWith(":") and not value.endsWith(" ") and
              value.toLowerAscii notin ["true", "false", "yes", "no", "null", "on", "off", "~"]
  if plain: value
  else: "\"" & value.replace("\\", "\\\\").replace("\"", "\\\"") & "\""

proc triggerList*(text: string): seq[string] =
  for item in text.split(','):
    let trigger = item.strip()
    if trigger.len > 0: result.add trigger

proc skillMarkdown*(draft: SkillDraft): string =
  ## The SKILL.md the AI service reads: YAML front matter, then the guidance.
  result = "---\nname: " & draft.name.strip() & "\ndescription: " & yamlText(draft.description.strip()) & "\n"
  let triggers = triggerList(draft.triggers)
  if triggers.len > 0:
    var quoted: seq[string]
    for trigger in triggers:
      quoted.add(if trigger.allCharsInSet(Letters + Digits + {' ', '-', '_', '.'}): trigger else: yamlText(trigger))
    result &= "triggers: [" & quoted.join(", ") & "]\n"
  result &= "always: " & (if draft.always: "true" else: "false") & "\n---\n" & draft.guidance.strip() & "\n"

proc unquote(value: string): string =
  let text = value.strip()
  if text.len >= 2 and text[0] == '"' and text[^1] == '"':
    result = text[1 ..< ^1].replace("\\\"", "\"").replace("\\\\", "\\")
  elif text.len >= 2 and text[0] == '\'' and text[^1] == '\'':
    result = text[1 ..< ^1].replace("''", "'")
  else:
    result = text

proc parseSkillDraft*(text: string): SkillDraft =
  ## A saved SKILL.md as designer fields; anything the designer cannot represent stays for the raw editor.
  let content = text.replace("\r\n", "\n")
  if not content.startsWith("---\n"): return
  let close = content.find("\n---", 4)
  if close < 0: return
  var bodyStart = close + 4
  while bodyStart < content.len and content[bodyStart] in {' ', '\t'}: inc bodyStart
  if bodyStart < content.len and content[bodyStart] == '\n': inc bodyStart
  for line in content[4 ..< close].split('\n'):
    if line.strip().len == 0: continue
    let colon = line.find(':')
    if colon <= 0 or line[0] in {' ', '\t', '-'}: return SkillDraft()  # nested YAML: raw editor
    let key = line[0 ..< colon].strip()
    let value = line[colon + 1 .. ^1].strip()
    case key
    of "name": result.name = unquote(value)
    of "description": result.description = unquote(value)
    of "always": result.always = value.toLowerAscii == "true"
    of "triggers":
      if value.startsWith("[") and value.endsWith("]"):
        var items: seq[string]
        for item in value[1 ..< ^1].split(','):
          if item.strip().len > 0: items.add unquote(item)
        result.triggers = items.join(", ")
      else:
        result.triggers = unquote(value)
    else: return SkillDraft()
  result.guidance = content[min(bodyStart, content.len) .. ^1].strip()
  result.parsed = true

proc validName*(name: string): bool =
  ## Lowercase letters, digits and dashes, 1-64 characters, not starting or ending with a dash.
  name.len in 1..64 and name.allCharsInSet({'a'..'z', '0'..'9', '-'}) and name[0] != '-' and name[^1] != '-'

proc looksLikeCredential(text: string): bool =
  let lowered = text.toLowerAscii
  for marker in ["password=", "password:", "passwd=", "api_key=", "apikey=", "secret=", "token=",
                 "-----begin", "bearer "]:
    if marker in lowered: return true

proc skillProblems*(draft: SkillDraft): seq[SkillProblem] =
  ## Every rule the draft breaks, each naming its field, in form order.
  if not validName(draft.name.strip()):
    result.add SkillProblem(field: "name",
      message: "Use lowercase letters, digits and dashes, for example vpn-access.")
  let description = draft.description.strip()
  if description.len == 0 or description.len > MaxDescription:
    result.add SkillProblem(field: "description",
      message: "Describe in at most " & $MaxDescription & " characters when this skill helps.")
  let triggers = triggerList(draft.triggers)
  var triggerProblem = triggers.len > MaxTriggers
  for trigger in triggers:
    if trigger.len > MaxTriggerCharacters: triggerProblem = true
  if triggerProblem:
    result.add SkillProblem(field: "triggers", message: "Up to " & $MaxTriggers & " words or phrases, each at most " &
      $MaxTriggerCharacters & " characters, separated by commas.")
  let guidance = draft.guidance.strip()
  if guidance.len == 0 or guidance.len > MaxGuidance:
    result.add SkillProblem(field: "guidance",
      message: "Write the guidance, at most " & $MaxGuidance & " characters.")
  elif looksLikeCredential(guidance) or looksLikeCredential(description) or looksLikeCredential(draft.triggers):
    result.add SkillProblem(field: "guidance",
      message: "A skill cannot contain credentials or personal identifiers.")

proc problemFor*(problems: seq[SkillProblem], field: string): string =
  for problem in problems:
    if problem.field == field: return problem.message
