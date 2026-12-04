## The skill designer (owner decision 4 Dec 2026): fields for name, description, triggers, always-on and guidance,
## checked live with the same rules the AI applies, and the SKILL.md those fields make.
import std/[strutils, unittest]
import ../src/app/skill_design

suite "skill fields to SKILL.md":
  test "the fields make the file the AI reads, triggers as a list":
    let draft = SkillDraft(name: "vpn-access", description: "How to answer VPN requests.",
                           triggers: "vpn, remote access", always: false,
                           guidance: "Check the user's group first.")
    check skillMarkdown(draft) == "---\nname: vpn-access\ndescription: How to answer VPN requests.\n" &
      "triggers: [vpn, remote access]\nalways: false\n---\nCheck the user's group first.\n"

  test "a description with YAML characters is quoted so it reads back the same":
    let draft = SkillDraft(name: "a", description: "Answers: short, \"plain\" # no jargon", guidance: "x")
    let text = skillMarkdown(draft)
    check "description: \"Answers: short, \\\"plain\\\" # no jargon\"" in text
    check parseSkillDraft(text).description == draft.description

  test "a YAML word like Yes or true stays text, quoted":
    for word in ["Yes", "true", "No", "null", "On"]:
      check ("description: \"" & word & "\"") in skillMarkdown(SkillDraft(name: "a", description: word, guidance: "g"))

  test "no triggers means no trigger line":
    check "triggers" notin skillMarkdown(SkillDraft(name: "a", description: "d", guidance: "g"))

suite "SKILL.md back to fields":
  test "a saved skill opens in the designer field by field":
    let text = "---\nname: password-reset\ndescription: How to answer password reset requests.\n" &
      "triggers: [password reset, locked out]\nalways: true\n---\nConfirm the user's identity first.\n"
    let draft = parseSkillDraft(text)
    check draft.name == "password-reset"
    check draft.triggers == "password reset, locked out"
    check draft.always
    check draft.guidance == "Confirm the user's identity first."
    check draft.parsed

  test "a file the designer cannot read is kept for the raw editor":
    let draft = parseSkillDraft("no front matter here")
    check not draft.parsed

suite "the AI's rules, checked live":
  test "a valid draft has no problems":
    check skillProblems(SkillDraft(name: "vpn-access", description: "d", guidance: "g")).len == 0

  test "each rule names its field":
    proc fields(draft: SkillDraft): seq[string] =
      for problem in skillProblems(draft): result.add problem.field
    check "name" in fields(SkillDraft(name: "VPN Access", description: "d", guidance: "g"))
    check "name" in fields(SkillDraft(name: "-vpn", description: "d", guidance: "g"))
    check "name" in fields(SkillDraft(name: "", description: "d", guidance: "g"))
    check "description" in fields(SkillDraft(name: "a", description: "", guidance: "g"))
    check "description" in fields(SkillDraft(name: "a", description: "x".repeat(301), guidance: "g"))
    check "guidance" in fields(SkillDraft(name: "a", description: "d", guidance: "  "))
    check "guidance" in fields(SkillDraft(name: "a", description: "d", guidance: "x".repeat(4001)))
    check "triggers" in fields(SkillDraft(name: "a", description: "d", guidance: "g",
                                          triggers: "1,2,3,4,5,6,7,8,9,10,11"))
    check "triggers" in fields(SkillDraft(name: "a", description: "d", guidance: "g",
                                          triggers: "x".repeat(61)))

  test "an obvious credential is flagged before sending; the AI still scans the rest":
    let draft = SkillDraft(name: "a", description: "d", guidance: "Use password=supersecret1 to log in.")
    check skillProblems(draft)[0].field == "guidance"
