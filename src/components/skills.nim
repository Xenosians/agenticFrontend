## The Skill Library (FR-090): the owner's reusable guidance for the answers Janus writes.
## It is one section of the Store page.
##
## A skill is a SKILL.md file. The library lists the owner's skills with their
## current version and when each applies, writes a new one from a template or
## uploads a file, turns one off or on, restores an older version and deletes one
## after confirmation. The AI service checks every skill before it is saved.

include karax/prelude
import std/[asyncjs, json]

import ../app/types
import ../app/skills
import ../app/skill_design
import ../app/extension_bridge
import ../api/extensions
import icons

type
  SkillEditor = object
    open: bool
    draft, error: string       ## draft: the raw SKILL.md (Advanced)
    busy: bool
    confirmDelete: string
    advanced: bool             ## raw file editing and upload
    fields: SkillDraft         ## the designer's fields (owner decision 4 Dec 2026)
    touched: bool              ## show field problems once the owner has typed or pressed Save
    switching: string          ## the skill whose Use switch is being saved ...
    switchedTo: bool           ## ... and the owner's choice, shown until the catalog is read again

var editor: SkillEditor


proc skillFileOutcome(): Future[cstring] {.importjs: """
(async () => {
  try {
    const f=document.getElementById('skillFile').files[0];
    if(!f) throw new Error('Choose a SKILL.md file.');
    if(f.size>40000) throw new Error('A skill file may hold at most 20000 characters.');
    let value;
    try { value=new TextDecoder('utf-8',{fatal:true}).decode(await f.arrayBuffer()); }
    catch { throw new Error('A skill file must be UTF-8 text.'); }
    return JSON.stringify({value});
  } catch(error) {
    return JSON.stringify({error: error && typeof error.message==='string' ? error.message : 'The skill file could not be read.'});
  }
})()
""".}


proc readSkillFile() {.async.} =
  try:
    let outcome = parseJson($(await skillFileOutcome()))
    if outcome.hasKey("error"):
      editor.error = outcome["error"].getStr
    else:
      editor.draft = outcome["value"].getStr
      editor.fields = parseSkillDraft(editor.draft)
      editor.advanced = not editor.fields.parsed
      editor.error = ""
  except CatchableError:
    editor.error = "The skill file could not be read."
  redraw(kxi)


proc sendSkill(state: AppState, action: string, payload: JsonNode, closeEditor = false) {.async.} =
  ## One skill change; the catalog is read again afterwards so the list shows the saved state.
  if editor.busy or not state.auth.authenticated: return
  editor.busy = true
  editor.error = ""
  if action == "skill_enable":
    # The switch keeps the owner's choice while it is saved; the busy redraw must not flick it back.
    editor.switching = payload["name"].getStr()
    editor.switchedTo = payload["enabled"].getBool()
  redraw(kxi)
  try:
    discard await extensionRequest(action, payload, state.auth.csrfToken)
    if closeEditor:
      editor.open = false
      editor.draft = ""
    editor.confirmDelete = ""
  except CatchableError as exc:
    editor.error = exc.msg
    editor.switching = ""  # refused: show the saved state again
  finally:
    editor.busy = false
  await refreshExtensions(state)
  editor.switching = ""
  redraw(kxi)


proc focusField(id: cstring) {.importjs: "(document.getElementById(#) || {focus() {}}).focus()".}


proc openEditor(text: string) =
  ## Opens the designer with the file's fields; a file the designer cannot represent opens in Advanced.
  let fields = parseSkillDraft(text)
  editor = SkillEditor(open: true, draft: text, fields: fields, advanced: not fields.parsed)


proc currentText(): string =
  if editor.advanced: editor.draft else: skillMarkdown(editor.fields)


proc fieldClass(problems: seq[SkillProblem], field: string, wide = false): cstring =
  var classes = "plugin-field"
  if wide: classes &= " plugin-field-wide"
  if editor.touched and problemFor(problems, field).len > 0: classes &= " field-invalid"
  cstring(classes)


proc fieldHint(problems: seq[SkillProblem], field, id, hint: string): VNode =
  let problem = if editor.touched: problemFor(problems, field) else: ""
  buildHtml(p(id = cstring(id), class = (if problem.len > 0: cstring"plugin-field-hint field-problem"
                                         else: cstring"plugin-field-hint"))):
    if problem.len > 0:
      icon("error", 12)
    text (if problem.len > 0: problem else: hint)


proc renderDesigner(problems: seq[SkillProblem]): VNode =
  result = buildHtml(tdiv(class = "skill-designer-fields")):
    tdiv(class = fieldClass(problems, "name")):
      label(`for` = "skillName"): text "Name"
      input(id = "skillName", `type` = "text", value = cstring(editor.fields.name), spellcheck = "false",
            placeholder = "vpn-access", `aria-describedby` = "skillNameHint", disabled = editor.busy,
            `aria-invalid` = (if editor.touched and problemFor(problems, "name").len > 0: cstring"true"
                              else: cstring"false")):
        proc oninput(event: Event, node: VNode) =
          editor.fields.name = $node.value
          editor.touched = true
      fieldHint(problems, "name", "skillNameHint", "Lowercase letters, digits and dashes.")
    tdiv(class = fieldClass(problems, "description", wide = true)):
      label(`for` = "skillDescription"): text "Description"
      input(id = "skillDescription", `type` = "text", value = cstring(editor.fields.description),
            placeholder = "How to answer VPN access requests.", `aria-describedby` = "skillDescriptionHint",
            disabled = editor.busy, maxlength = "300"):
        proc oninput(event: Event, node: VNode) =
          editor.fields.description = $node.value
          editor.touched = true
      fieldHint(problems, "description", "skillDescriptionHint", "When this skill helps, in one sentence.")
    tdiv(class = fieldClass(problems, "triggers", wide = true)):
      label(`for` = "skillTriggers"): text "Triggers"
      input(id = "skillTriggers", `type` = "text", value = cstring(editor.fields.triggers),
            placeholder = "vpn, remote access", `aria-describedby` = "skillTriggersHint", disabled = editor.busy):
        proc oninput(event: Event, node: VNode) =
          editor.fields.triggers = $node.value
          editor.touched = true
      fieldHint(problems, "triggers", "skillTriggersHint",
                "Words or phrases, separated by commas. A request that mentions one uses this skill.")
    label(class = "skill-always"):
      input(`type` = "checkbox", role = "switch", checked = editor.fields.always, disabled = editor.busy):
        proc onchange(event: Event, node: VNode) = editor.fields.always = not editor.fields.always
      span: text "Use for every answer"
    tdiv(class = fieldClass(problems, "guidance", wide = true)):
      label(`for` = "skillGuidance"): text "Guidance"
      textarea(id = "skillGuidance", class = "skill-draft", rows = "6", value = cstring(editor.fields.guidance),
               `aria-describedby` = "skillGuidanceHint", disabled = editor.busy):
        proc oninput(event: Event, node: VNode) =
          editor.fields.guidance = $node.value
          editor.touched = true
      fieldHint(problems, "guidance", "skillGuidanceHint",
                "How Janus should write the answer. It never changes what Janus does or what needs approval.")


proc renderEditor(state: AppState): VNode =
  let problems = if editor.advanced: @[] else: skillProblems(editor.fields)
  result = buildHtml(tdiv(class = "skill-editor skill-designer")):
    tdiv(class = "skill-designer-body"):
      if editor.advanced:
        tdiv(class = "skill-designer-fields"):
          label(`for` = "skillDraft", class = "review-label"): text "Skill file"
          textarea(id = "skillDraft", class = "skill-draft", rows = "16", spellcheck = "false",
                   `aria-label` = "Skill file", value = cstring(editor.draft), disabled = editor.busy):
            proc oninput(event: Event, node: VNode) = editor.draft = $node.value
      else:
        renderDesigner(problems)
      tdiv(class = "skill-preview"):
        span(class = "review-label", id = "skillPreviewLabel"):
          text (if problems.len > 0: "SKILL.md · not saved until the marked fields are fixed" else: "SKILL.md")
        pre(class = "skill-preview-text", `aria-labelledby` = "skillPreviewLabel"):
          text currentText()
    tdiv(class = "skill-editor-actions"):
      button(class = "secondary-action skill-advanced-toggle", disabled = editor.busy,
             `aria-pressed` = (if editor.advanced: cstring"true" else: cstring"false")):
        text (if editor.advanced: "Back to the designer" else: "Advanced: edit the file")
        proc onclick(event: Event, node: VNode) =
          if editor.advanced:
            let fields = parseSkillDraft(editor.draft)
            if fields.parsed:
              editor.fields = fields
              editor.advanced = false
              editor.error = ""
            else:
              editor.error = "This file has settings the designer cannot show. Keep editing it here."
          else:
            editor.draft = skillMarkdown(editor.fields)
            editor.advanced = true
      if editor.advanced:
        label(class = "secondary-action skill-upload"):
          text "Upload SKILL.md"
          input(id = "skillFile", `type` = "file", accept = ".md,text/markdown,text/plain",
                class = "visually-hidden", disabled = editor.busy):
            proc onchange(event: Event, node: VNode) = discard readSkillFile()
      button(class = "secondary-action", disabled = editor.busy):
        text "Cancel"
        proc onclick(event: Event, node: VNode) =
          editor = SkillEditor()
      button(class = "plugin-primary", disabled = editor.busy):
        text (if editor.busy: "Saving…" else: "Save skill")
        proc onclick(event: Event, node: VNode) =
          editor.touched = true
          let text = currentText()
          let problem = if editor.advanced: skillFileProblem(text)
                        elif problems.len > 0: "Fix the marked fields, then save."
                        else: skillFileProblem(text)
          if problem.len > 0:
            editor.error = problem
            # Take the owner to the first field to fix.
            if not editor.advanced and problems.len > 0:
              let target = case problems[0].field
                of "name": "skillName"
                of "description": "skillDescription"
                of "triggers": "skillTriggers"
                else: "skillGuidance"
              focusField(cstring(target))
          else:
            discard sendSkill(state, "skill_save", %*{"text": text}, closeEditor = true)


proc renderRestore(state: AppState, version: SkillVersion): VNode =
  ## One restore button. Its own proc, so the click keeps this version's identity:
  ## closures made inside a loop would all share the loop's last value.
  result = buildHtml(button(class = "secondary-action", disabled = editor.busy,
                            `aria-label` = cstring("Restore version " & $version.version))):
    text "Restore v" & $version.version
    proc onclick(event: Event, node: VNode) =
      discard sendSkill(state, "skill_restore", %*{"id": version.id})


proc renderSkill(state: AppState, row: SavedSkill): VNode =
  result = buildHtml(article(class = "skill-row")):
    tdiv(class = "skill-heading"):
      strong(class = "skill-name"): text row.name
      span(class = "skill-meta"):
        text "Version " & $row.version & (if row.enabled: "" else: " · Off") &
          (if row.builtin: " · " & skillOrigin(row) else: "")
      label(class = "skill-toggle"):
        input(`type` = "checkbox", role = "switch",
              checked = (if editor.switching == row.name: editor.switchedTo else: row.enabled),
              disabled = editor.busy, `aria-label` = cstring("Use " & row.name)):
          proc onchange(event: Event, node: VNode) =
            discard sendSkill(state, "skill_enable", %*{"name": row.name, "enabled": not row.enabled})
        span: text "Use"
    if row.description.len > 0:
      p(class = "skill-meta"): text row.description
    p(class = "skill-meta"): text skillUse(row)
    tdiv(class = "skill-actions"):
      button(class = "secondary-action", disabled = editor.busy):
        text "Edit"
        proc onclick(event: Event, node: VNode) = openEditor(row.text)
      for version in row.versions:
        if version.version != row.version:
          renderRestore(state, version)
      if editor.confirmDelete == row.name:
        button(class = "secondary-action danger", disabled = editor.busy,
               `aria-label` = cstring("Delete " & row.name & " and its versions")):
          text "Delete " & row.name & " and its versions"
          proc onclick(event: Event, node: VNode) =
            discard sendSkill(state, "skill_delete", %*{"name": row.name})
        button(class = "secondary-action", disabled = editor.busy):
          text "Keep"
          proc onclick(event: Event, node: VNode) = editor.confirmDelete = ""
      else:
        button(class = "secondary-action", disabled = editor.busy):
          text "Delete"
          proc onclick(event: Event, node: VNode) = editor.confirmDelete = row.name


proc renderSkillLibrary*(state: AppState): VNode =
  let rows = catalogSkills(state.extensionCatalog)
  result = buildHtml(tdiv(class = "skills-view")):
    tdiv(class = "skills-header"):
      p(class = "skills-note"):
        text "Your written guidance for answers, as SKILL.md files. A skill shapes how an answer " &
             "is written, never which operation runs or what needs approval."
      if not editor.open:
        button(class = "plugin-primary"):
          text "New skill"
          proc onclick(event: Event, node: VNode) = openEditor(skillTemplate)
    if editor.error.len > 0:
      p(class = "operation-error", role = "alert"): text editor.error
    if editor.open:
      renderEditor(state)
    if rows.len == 0:
      p(class = "skills-empty"):
        text "No skills yet. Write one or upload a SKILL.md file; it applies when a request " &
             "mentions one of its triggers."
    for row in rows:
      renderSkill(state, row)
