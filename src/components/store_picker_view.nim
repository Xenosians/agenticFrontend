## A searchable model picker in a dialog (owner direction 8 Dec 2026: "not dropdown ... more like a pop-up and or
## searchable table, because of the many model, with like add button on the like top right, close button etc, again
## modularity but works").
##
## One dialog for every place a store model is chosen: the connection form's "Store model" field and each
## specialist's model. The caller passes what choosing a row does; the dialog owns its search, its keyboard (Escape
## closes, Enter on a row chooses it) and its focus (the search field when it opens, the opening button after).

include karax/prelude
import std/[json, sequtils, strutils]
import ../app/types
import ../app/store_picker
import icons

type
  PickerChoice* = proc(entry: StoreEntry)

var
  pickerOpen = false
  pickerTitle = ""
  pickerFor = ""            ## the id of the button that opened it (focus returns there)
  pickerQuery = ""
  pickerLoadableOnly = false
  pickerChosen = ""         ## the row the owner highlighted
  pickerOnChoose: PickerChoice
  pickerAddLabel = ""       ## the top-right action's label ("" hides it)
  pendingPickerFocus = ""

proc eventKey(event: Event): cstring {.importjs: "#.key".}
proc stopEvent(event: Event) {.importjs: "((e) => { e.preventDefault(); e.stopPropagation(); })(#)".}
proc focusById(id: cstring) {.importjs: "document.getElementById(#)?.focus()".}
proc onBackdrop(event: Event): bool {.importjs: "((e) => e.target === e.currentTarget)(#)".}

proc storePickerOpen*(): bool = pickerOpen

proc openStorePicker*(title, openerId, current, addLabel: string, onChoose: PickerChoice) =
  pickerOpen = true
  pickerTitle = title
  pickerFor = openerId
  pickerQuery = ""
  pickerLoadableOnly = false
  pickerChosen = current
  pickerAddLabel = addLabel
  pickerOnChoose = onChoose
  pendingPickerFocus = "storePickerSearch"

proc closeStorePicker*() =
  pickerOpen = false
  pickerOnChoose = nil
  pendingPickerFocus = pickerFor

proc afterStorePickerRender*() =
  ## Focus the search field when the dialog opens, the opener when it closes (called after each render).
  if pendingPickerFocus.len > 0:
    focusById(cstring(pendingPickerFocus))
    pendingPickerFocus = ""

proc choose(entries: seq[StoreEntry], name: string) =
  let index = findEntry(entries, name)
  if index < 0 or not entries[index].loadable or pickerOnChoose == nil: return
  let onChoose = pickerOnChoose
  closeStorePicker()
  onChoose(entries[index])

proc nameParts(name: string): seq[string] =
  ## The name cut after each '/' and '-' (store names are long paths), so it wraps only there.
  var part = ""
  for ch in name:
    part.add ch
    if ch in {'/', '-'}:
      result.add part
      part = ""
  if part.len > 0:
    result.add part

proc breakableName(name: string): VNode =
  let parts = nameParts(name)
  result = buildHtml(strong):
    for index, part in parts:
      text part
      if index < parts.high:
        wbr()

proc rowId(name: string): string =
  ## A DOM id for a row (store names hold '/', '.', '-').
  result = "storePickerRow-"
  for ch in name:
    result.add (if ch in {'a'..'z', 'A'..'Z', '0'..'9'}: ch else: '_')

proc renderRow(entries: seq[StoreEntry], entry: StoreEntry): VNode =
  let chosen = entry.name == pickerChosen
  let name = entry.name
  result = buildHtml(tr(id = cstring(rowId(name)),
      class = (if not entry.loadable: cstring"store-picker-row disabled"
               elif chosen: cstring"store-picker-row chosen" else: cstring"store-picker-row"),
      `aria-selected` = (if chosen: cstring"true" else: cstring"false"),
      `aria-disabled` = (if entry.loadable: cstring"false" else: cstring"true"),
      tabindex = (if entry.loadable: cstring"0" else: cstring"-1"),
      `data-name` = cstring(name))):
    td(class = "store-picker-name"):
      tdiv(class = "store-picker-name-line"):
        breakableName(name)
        if chosen:
          span(class = "store-picker-check", `aria-hidden` = "true"): icon("check", 14)
      # A model name in the description (hub-main) never breaks at its hyphen: U+2011 is a non-breaking hyphen.
      let detail = detailLabel(entry).replace("-", "\u2011")
      if detail.len > 0:
        span(class = "store-picker-detail"): text detail
      span(class = "store-picker-meta"):
        text kindLabel(entry) & " · " & (if entry.version > 0: "v" & $entry.version else: "—") & " · " &
          sizeLabel(entry.bytes)
    td(class = "store-picker-kind"): text kindLabel(entry)
    td(class = "store-picker-version"): text (if entry.version > 0: "v" & $entry.version else: "—")
    td(class = "store-picker-size"): text sizeLabel(entry.bytes)
    proc onclick(event: Event, node: VNode) =
      if entry.loadable:
        pickerChosen = name
    proc ondblclick(event: Event, node: VNode) =
      choose(entries, name)
    proc onkeydown(event: Event, node: VNode) =
      if eventKey(event) == "Enter" or eventKey(event) == " ":
        stopEvent(event)
        choose(entries, name)

proc renderStorePicker*(state: AppState): VNode =
  ## The dialog, or nothing while it is closed. Rendered once, at the top of the settings page.
  if not pickerOpen:
    return buildHtml(tdiv(class = "store-picker-closed", hidden = true))
  let entries = storeEntries(state.extensionCatalog)
  let rows = storeRows(entries, pickerQuery, loadableOnly = pickerLoadableOnly)
  let loadable = rows.countIt(it.loadable)
  let chosenIndex = findEntry(entries, pickerChosen)
  let canChoose = chosenIndex >= 0 and entries[chosenIndex].loadable and not state.extensionBusy
  result = buildHtml(tdiv(class = "store-picker-backdrop")):
    tdiv(class = "store-picker", role = "dialog", `aria-modal` = "true", `aria-labelledby` = "storePickerTitle"):
      tdiv(class = "store-picker-header"):
        tdiv(class = "store-picker-heading"):
          h3(id = "storePickerTitle"): text pickerTitle
          p(class = "store-picker-summary", role = "status"):
            text $entries.len & " in the model store · " & $rows.len & " shown · " & $loadable & " of them can load here"
        tdiv(class = "store-picker-header-actions"):
          if pickerAddLabel.len > 0:
            button(id = "storePickerAdd", class = "plugin-primary store-picker-add", disabled = not canChoose,
                   title = cstring(if canChoose: pickerAddLabel else: "Choose a row first")):
              icon("plus", 15)
              span: text pickerAddLabel
              proc onclick(event: Event, node: VNode) =
                choose(entries, pickerChosen)
          button(id = "storePickerClose", class = "plugin-icon-button store-picker-close",
                 title = "Close", `aria-label` = "Close"):
            icon("close", 16)
            proc onclick(event: Event, node: VNode) =
              closeStorePicker()
      tdiv(class = "store-picker-tools"):
        tdiv(class = "plugin-search store-picker-search"):
          icon("search", 16)
          input(id = "storePickerSearch", `type` = "search", placeholder = "Search by name, base or kind",
                `aria-label` = "Search the model store", value = cstring(pickerQuery), autocomplete = "off"):
            proc oninput(event: Event, node: VNode) =
              pickerQuery = $node.value
            proc onkeydown(event: Event, node: VNode) =
              if eventKey(event) == "Enter" and rows.len > 0 and rows[0].loadable:
                stopEvent(event)
                choose(entries, rows[0].name)
        label(class = "store-picker-filter"):
          input(`type` = "checkbox", checked = pickerLoadableOnly, `aria-label` = "Only what loads here"):
            proc onchange(event: Event, node: VNode) =
              pickerLoadableOnly = not pickerLoadableOnly
          span: text "Only what loads here"
      if storeEntries(state.extensionCatalog).len == 0:
        p(class = "store-picker-empty", role = "status"):
          text "The model store lists nothing right now. If its server is off, try again when it is back."
      elif rows.len == 0:
        p(class = "store-picker-empty", role = "status"): text "Nothing in the store matches \"" & pickerQuery & "\"."
      else:
        tdiv(class = "store-picker-table-wrap"):
          table(class = "store-picker-table", `aria-label` = "Models in the store"):
            thead:
              tr:
                th(scope = "col"): text "Name"
                th(scope = "col", class = "store-picker-kind"): text "Kind"
                th(scope = "col", class = "store-picker-version"): text "Version"
                th(scope = "col", class = "store-picker-size"): text "Size"
            tbody:
              for entry in rows:
                renderRow(entries, entry)
      if state.extensionError.len > 0:
        p(class = "operation-error", role = "alert"): text state.extensionError
      proc onkeydown(event: Event, node: VNode) =
        if eventKey(event) == "Escape":
          stopEvent(event)
          closeStorePicker()
    proc onclick(event: Event, node: VNode) =
      # A click on the backdrop itself (not inside the dialog) closes it.
      if onBackdrop(event):
        closeStorePicker()
