include karax/prelude

import std/[json, strutils]
import ../api/connection_check

import ../app/[types, extension_bridge]
import ../app/connection_draft
import ../app/dataset_versions
import ../app/dataset_file_types
import ../app/lua_transforms
import ../app/knowledge_crawl
import ../api/connection_options
import brand
import server_links_view
import icons
import store_picker_view
import ../app/store_picker


proc updateDatasetFilePicker(accepted, sameAccepted: cstring) {.importjs: """
(() => {
  const input = document.getElementById('datasetFile');
  if (input && input.accept !== #) input.accept = #;
})()
""".}


proc syncDatasetFilePicker*(state: AppState) =
  ## Offers the file types the chosen purpose accepts. Karax renders the picker with a
  ## fixed `accept`: when Karax patches a file input's attributes it also resets the
  ## element's value, which would silently drop a file the owner already chose. The
  ## application calls this after each render instead.
  let accepted = cstring(datasetFileAccept(state.datasetPurpose))
  updateDatasetFilePicker(accepted, accepted)


proc nodeText(
  node: JsonNode,
  key: string
): string =

  if node != nil and
     node.kind == JObject and
     node.hasKey(key) and
     node[key].kind == JString:

    return node[key].getStr

  return ""


proc nodeBool(
  node: JsonNode,
  key: string
): bool =

  if node != nil and
     node.kind == JObject and
     node.hasKey(key) and
     node[key].kind == JBool:

    return node[key].getBool

  return false


proc arrayLength(
  state: AppState,
  key: string
): int =

  if state.extensionCatalog != nil and
     state.extensionCatalog.kind == JObject and
     state.extensionCatalog.hasKey(key) and
     state.extensionCatalog[key].kind == JArray:

    return state.extensionCatalog[key].len

  return 0


proc selection(
  state: AppState,
  key: string
): string =

  if state.extensionCatalog != nil and
     state.extensionCatalog.kind == JObject and
     state.extensionCatalog.hasKey("selected"):

    let selected =
      state.extensionCatalog["selected"]

    if selected.kind == JObject and
       selected.hasKey(key) and
       selected[key].kind == JString:

      return selected[key].getStr

  return ""


proc resourceName(
  state: AppState,
  resourceId: string,
  fallback: string
): string =

  if resourceId.len == 0:
    return fallback

  if state.extensionCatalog == nil or
     state.extensionCatalog.kind != JObject or
     not state.extensionCatalog.hasKey("resources"):

    return resourceId

  for row in state.extensionCatalog["resources"]:

    if nodeText(
         row,
         "id"
       ) == resourceId:

      let name =
        nodeText(
          row,
          "name"
        )

      if name.len > 0:
        # Versions of one dataset share a name, so a dataset is named with its version.
        return if nodeText(row, "kind") == "dataset": datasetTitle(row) else: name

  return resourceId


proc activeContextNames*(
  state: AppState
): tuple[model, dataset: string] =
  ## The active model and reference dataset as the Personal section names
  ## them, so the workspace header and the selection cards always agree.
  ## An empty model means the catalog has not loaded; an empty dataset means
  ## none is selected.
  if state.extensionCatalog == nil or
     state.extensionCatalog.kind != JObject:
    return ("", "")

  result.model = resourceName(
    state,
    selection(state, "model_id"),
    "Default local models"
  )

  let datasetId =
    selection(state, "dataset_id")

  if datasetId.len > 0:
    result.dataset = resourceName(state, datasetId, "Reference dataset")


proc openActiveContext*(
  state: AppState
) =
  ## The header context opens the Personal section, where the selection changes.
  state.pluginSection = "personal"


proc matchesSearch(
  state: AppState,
  values: varargs[string]
): bool =

  let query =
    state.pluginSearchDraft
      .strip()
      .toLowerAscii()

  if query.len == 0:
    return true

  for value in values:

    if query in
       value.toLowerAscii():

      return true

  return false


proc setPluginSection(
  state: AppState,
  section: string
) =

  state.pluginSection =
    section

  redraw(kxi)


proc tabClass(
  state: AppState,
  section: string
): cstring =

  if state.pluginSection == section:
    cstring"plugin-tab active"
  else:
    cstring"plugin-tab"


proc textField(
  labelText: string,
  value: string,
  change: proc(value: string),
  secret = false,
  placeholder = ""
): VNode =

  result = buildHtml(
    tdiv(class = "plugin-field")
  ):

    label:
      text labelText

    input(
      `type` =
        if secret:
          cstring"password"
        else:
          cstring"text",

      value = cstring(value),
      placeholder = cstring(placeholder),
      `aria-label` = cstring(labelText)
    ):

      proc oninput(
        event: Event,
        node: VNode
      ) =

        change(
          $node.value
        )


proc resetConnectionOptions(state: AppState) =
  state.clearUsageDraft()

proc renderAnswerSettings(state: AppState): VNode =
  ## Answer length and instructions apply to every connection; the request
  ## timeout and retries only to providers reached over the network.
  result = buildHtml(details(class = "connection-advanced plugin-field-wide",
                             open = state.connectionInstructions.len > 0 or state.connectionAnswerTokens.len > 0)):
    summary(role = "button", `aria-label` = "Answer and request settings"):
      text "Answer and request settings"
    tdiv(class = "plugin-form-grid connection-advanced-body"):
      tdiv(class = "plugin-field plugin-field-wide"):
        label(`for` = "connectionInstructions"): text "Instructions for answers"
        textarea(id = "connectionInstructions", class = "connection-instructions", rows = "3",
                 maxlength = cstring($MaxInstructionCharacters),
                 placeholder = "Optional, for example: Answer in Bahasa Indonesia and keep it short.",
                 value = cstring(state.connectionInstructions)):
          proc oninput(event: Event, node: VNode) = state.connectionInstructions = $node.value
      tdiv(class = "plugin-field-hint plugin-field-wide"):
        text "Shapes the wording of answers only. It cannot change tools, approvals or permissions."
      textField("Answer length (tokens)", state.connectionAnswerTokens,
        proc(value: string) = state.connectionAnswerTokens = value,
        placeholder = "32 to 1024; empty for the default")
      if state.connectionBackend in ["http", "pi", "opencode"]:
        textField("Request timeout (seconds)", state.connectionTimeout,
          proc(value: string) = state.connectionTimeout = value,
          placeholder = "5 to 600; empty for the default")
        textField("Retries when the provider is busy", state.connectionRetries,
          proc(value: string) = state.connectionRetries = value,
          placeholder = "0 to 3")
        textField("First retry wait (seconds)", state.connectionRetryWait,
          proc(value: string) = state.connectionRetryWait = value,
          placeholder = "0 to 10; doubles each retry")
        tdiv(class = "plugin-field-hint plugin-field-wide"):
          text "Only busy or unreachable providers are retried. A timed-out request is not sent twice."

proc renderUsageControls(state: AppState): VNode =
  result = buildHtml(tdiv(class = "plugin-form-grid")):
    let networkingChoices = networkingInferenceChoices(state.extensionCatalog)
    if networkingChoices.len > 0:
      tdiv(class = "plugin-field plugin-field-wide"):
        label: text "Networking model"
        select(class = "plugin-select", `aria-label` = "Networking model", value = cstring(
          if state.connectionNetworkingInference.len > 0: state.connectionNetworkingInference
          else: networkingInferenceDefault(state.extensionCatalog))):
          for choice in networkingChoices:
            option(value = cstring(choice.id)): text choice.label
          proc onchange(event: Event, node: VNode) =
            state.connectionNetworkingInference = $node.value
        tdiv(class = "plugin-field-hint"):
          if state.connectionNetworkingInference == "selected_model":
            if state.connectionBackend in ["local", "uploaded"]:
              text "Network requests use this local model, without your reference data."
            else:
              text "Network requests and device details go to this provider, without your reference data."
          else:
            text "Network requests use the built-in networking model."
    let passageChoices = referencePassageChoices(state.extensionCatalog)
    if passageChoices.len > 0 and state.connectionBackend in ["http", "pi", "opencode"]:
      let chosen =
        if state.connectionReferencePassages.len > 0: state.connectionReferencePassages
        else: referencePassageDefault(state.extensionCatalog)
      tdiv(class = "plugin-field plugin-field-wide"):
        label: text "Your reference data"
        select(class = "plugin-select", `aria-label` = "Your reference data", value = cstring(chosen)):
          for choice in passageChoices:
            option(value = cstring(choice.id)): text choice.label
          proc onchange(event: Event, node: VNode) =
            state.connectionReferencePassages = $node.value
        tdiv(class = "plugin-field-hint"):
          if chosen == "send":
            text "Matching passages of your reference data go to this provider with your question."
          else:
            text "Janus shows matching passages itself and never sends them to this provider."
    if state.connectionBackend in ["http", "pi", "opencode"]:
      textField("Provider tokens per minute", state.connectionTpm,
        proc(value: string) = state.connectionTpm = value,
        placeholder = "Optional: your account's limit")
      textField("Provider requests per minute", state.connectionRpm,
        proc(value: string) = state.connectionRpm = value,
        placeholder = "Optional: your account's limit")
      textField("Maximum queue wait (seconds)", state.connectionMaxWait,
        proc(value: string) = state.connectionMaxWait = value,
        placeholder = "Leave empty for the server default")
    let efforts = reasoningEffortsFor(state.extensionCatalog, state.connectionBackend,
                                      state.connectionModel, state.connectionUrl)
    if efforts.len > 0:
      tdiv(class = "plugin-field"):
        label:
          text "Reasoning effort"
        select(class = "plugin-select", `aria-label` = "Reasoning effort", value = cstring(state.connectionReasoning)):
          option(value = ""): text "Provider default"
          for effort in efforts:
            option(value = cstring(effort)): text effort.capitalizeAscii()
          proc onchange(event: Event, node: VNode) =
            state.connectionReasoning = $node.value
      tdiv(class = "plugin-field-hint plugin-field-wide"):
        text "Optional; only for models that support it."
    let thinkingModes = thinkingModesFor(state.extensionCatalog, state.connectionBackend,
                                         state.connectionModel, state.connectionUrl)
    if thinkingModes.len > 0:
      tdiv(class = "plugin-field"):
        label:
          text "Thinking"
        select(class = "plugin-select", `aria-label` = "Thinking", value = cstring(state.connectionThinking)):
          option(value = ""): text "Automatic"
          for mode in thinkingModes:
            option(value = cstring(mode)): text mode.capitalizeAscii()
          proc onchange(event: Event, node: VNode) =
            state.connectionThinking = $node.value
      tdiv(class = "plugin-field-hint plugin-field-wide"):
        text "Automatic turns thinking off when the model allows it, for faster answers."
    if state.connectionBackend in ["http", "pi", "opencode"]:
      tdiv(class = "plugin-field-hint plugin-field-wide"):
        text "Use your provider account's limits, or leave them empty."
    renderAnswerSettings(state)

proc renderUsageSettings(state: AppState): VNode =
  result = buildHtml(tdiv(class = "plugin-content-section")):
    h3: text "Model settings: " & state.connectionName
    p: text "Your saved key is kept."
    renderUsageControls(state)
    button(class = "plugin-primary", disabled = state.extensionBusy):
      text (if state.extensionBusy: "Saving…" else: "Save settings")
      proc onclick(event: Event, node: VNode) =
        discard saveConnectionOptions(state, existing = true)
    button(class = "plugin-action-button", disabled = state.extensionBusy):
      text "Back to connections"
      proc onclick(event: Event, node: VNode) =
        setPluginSection(state, "personal")

proc providerGlyph(
  id: string
): string =

  case id

  of "anthropic":
    "A"

  of "groq":
    "G"

  of "openrouter-free":
    "OR"

  of "ollama-local":
    "O"

  of "lm-studio-local":
    "LM"

  else:
    "AI"


proc resourceGlyph(
  row: JsonNode
): string =

  case nodeText(
         row,
         "kind"
       )

  of "model":
    "AI"

  of "dataset":
    "D"

  else:
    "P"


proc resourceStatus(item: JsonNode, inUse: bool): string =
  ## "Model · Ready · In use": what it is, its state, and whether it serves requests now.
  result = nodeText(item, "kind").capitalizeAscii() & " · " & nodeText(item, "state").capitalizeAscii()
  if nodeBool(item, "insecure_transport"): result &= " · Unencrypted"
  if inUse: result &= " · In use"


proc renderInstalledResource(state: AppState, item: JsonNode, inUse: bool): VNode =
  # Procedure arguments give each rendered row its own callback binding.
  let section = if nodeText(item, "kind") == "dataset": "data" else: "personal"
  result = buildHtml(button(class = (if inUse: cstring"installed-item in-use" else: cstring"installed-item"),
                            `aria-current` = (if inUse: cstring"true" else: cstring(nil)))):
    span(class = "installed-icon"):
      text resourceGlyph(item)
    tdiv:
      strong:
        text (if nodeText(item, "kind") == "dataset": datasetTitle(item) else: nodeText(item, "name"))
      span:
        text resourceStatus(item, inUse)
    proc onclick(event: Event, node: VNode) =
      setPluginSection(state, section)


proc renderInstalledRail(
  state: AppState
): VNode =
  ## Each saved model and dataset once; the ones serving requests are marked in place.
  let
    selectedModel = selection(state, "model_id")
    selectedDataset = selection(state, "dataset_id")

  result = buildHtml(
    aside(class = "plugin-installed")
  ):

    tdiv(class = "plugin-installed-header"):

      strong:
        text "Installed"

      span:
        text (
          $arrayLength(
            state,
            "resources"
          )
        )

    if state.extensionCatalog != nil and
       state.extensionCatalog.hasKey("resources"):

      for row in state.extensionCatalog["resources"]:
        if matchesSearch(state, nodeText(row, "name"), nodeText(row, "kind"), nodeText(row, "backend")):
          let id = nodeText(row, "id")
          renderInstalledResource(state, row, id.len > 0 and id in [selectedModel, selectedDataset])


proc renderCurrentSelection(
  state: AppState
): VNode =

  let
    modelId =
      selection(
        state,
        "model_id"
      )

    datasetId =
      selection(
        state,
        "dataset_id"
      )

  result = buildHtml(
    tdiv(class = "plugin-selection-grid")
  ):

    tdiv(class = "plugin-selection-card"):

      tdiv(class = "selection-heading"):

        span(class = "plugin-icon"):
          text "AI"

        tdiv:

          span:
            text "Active model"

          strong:
            text resourceName(
              state,
              modelId,
              "Default local models"
            )

      select(
        class = "plugin-select",
        `aria-label` = "Active model",
        disabled = state.extensionBusy
      ):

        option(
          value = "",
          selected =
            modelId == ""
        ):
          text "Default local models"

        for row in state.extensionCatalog["resources"]:

          if nodeText(
               row,
               "kind"
             ) == "model":

            option(
              value = cstring(
                nodeText(
                  row,
                  "id"
                )
              ),

              selected =
                nodeText(
                  row,
                  "id"
                ) == modelId
            ):

              text nodeText(
                row,
                "name"
              )

        proc onchange(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "select",
            %*{
              "model_id":
                $node.value,

              "dataset_id":
                datasetId
            }
          )

    tdiv(class = "plugin-selection-card"):

      tdiv(class = "selection-heading"):

        span(class = "plugin-icon"):
          text "R"

        tdiv:

          span:
            text "Reference data"

          strong:
            text resourceName(
              state,
              datasetId,
              "All reference data"
            )

      select(
        class = "plugin-select",
        `aria-label` = "Reference dataset",
        disabled = state.extensionBusy
      ):

        option(
          value = "",
          selected =
            datasetId == ""
        ):
          text "All reference data"

        for row in state.extensionCatalog["resources"]:

          if nodeText(
               row,
               "kind"
             ) == "dataset" and
             nodeText(
               row,
               "purpose"
             ) == "rag":

            option(
              value = cstring(
                nodeText(
                  row,
                  "id"
                )
              ),

              selected =
                nodeText(
                  row,
                  "id"
                ) == datasetId
            ):

              text datasetTitle(row)

        proc onchange(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "select",
            %*{
              "model_id":
                modelId,

              "dataset_id":
                $node.value
            }
          )


proc roleAssignment(
  state: AppState,
  role: string
): string =
  ## "" follows the active model; "local" pins the specialist's own model.

  if state.extensionCatalog != nil and
     state.extensionCatalog.kind == JObject and
     state.extensionCatalog.hasKey("role_assignments") and
     state.extensionCatalog["role_assignments"].kind == JObject:

    return nodeText(
      state.extensionCatalog["role_assignments"],
      role
    )

  return ""


proc roleLabel(
  role: string
): string =

  result = role.replace("-specialist", "").replace("-", " ")
  if result.len > 0:
    result[0] = result[0].toUpperAscii()


proc renderRoleRow(
  state: AppState,
  role: JsonNode
): VNode =
  ## One specialist row. Kept in its own proc so each change handler captures
  ## this row's role; closures created inside a loop would share the last one.

  let
    roleId = nodeText(role, "id")
    assigned = roleAssignment(state, roleId)
    localModel = nodeText(role, "local_model")

  result = buildHtml(
    tdiv(class = "plugin-role-row")
  ):

    tdiv(class = "plugin-role-copy"):

      # The role's description is written for the model that routes requests;
      # its name is enough to choose a model here.
      strong:
        text roleLabel(roleId)

    select(
      class = "plugin-select",
      `aria-label` = cstring(roleLabel(roleId) & " model"),
      disabled = state.extensionBusy
    ):

      option(
        value = "",
        selected = assigned == ""
      ):
        text "Same as active model"

      option(
        value = "local",
        selected = assigned == "local"
      ):
        text "Local · " & localModel

      for row in state.extensionCatalog["resources"]:

        if nodeText(row, "kind") == "model" and
           nodeText(row, "state") == "ready":

          option(
            value = cstring(nodeText(row, "id")),
            selected = nodeText(row, "id") == assigned
          ):
            text nodeText(row, "name")

      proc onchange(
        event: Event,
        node: VNode
      ) =

        discard changeExtension(
          state,
          "assign_role",
          %*{
            "role": roleId,
            "model_id": $node.value
          }
        )

    if storeIndexOffered(state.extensionCatalog) and storeEntries(state.extensionCatalog).len > 0:
      # Any model in the store, chosen for this area (owner direction 8 Dec 2026): saved as a connection and
      # assigned in one step by the server (only a server that sends the store index offers that step).
      let openerId = "rolePick-" & roleId
      button(id = cstring(openerId), class = "secondary-action plugin-role-pick", disabled = state.extensionBusy,
             `aria-haspopup` = "dialog", `aria-label` = cstring("Choose a store model for " & roleLabel(roleId))):
        icon("model-store", 14)
        span: text "Store"
        proc onclick(event: Event, node: VNode) =
          openStorePicker("Model for " & roleLabel(roleId), openerId, "", "Use for " & roleLabel(roleId),
            proc(entry: StoreEntry) =
              discard changeExtension(state, "assign_role", %*{"role": roleId, "store_model": entry.name}))


proc renderSpecialistModels(
  state: AppState
): VNode =
  ## The active model runs the hub (routing and answers); each specialist can
  ## follow it, use its own local model, or use another saved connection.

  result = buildHtml(
    tdiv(class = "plugin-role-section")
  ):

    tdiv(class = "plugin-role-heading"):

      strong:
        text "Specialist models"

      span:
        text "Each area can use the active model or its own."

    tdiv(class = "plugin-role-grid"):

      for role in state.extensionCatalog["specialist_roles"]:

        renderRoleRow(
          state,
          role
        )


proc renderProviderPreset(state: AppState, preset: JsonNode): VNode =
  let
    name = nodeText(preset, "name")
    description = nodeText(preset, "description")
    model = nodeText(preset, "recommended_model")
  result = buildHtml(tdiv(class = "marketplace-card")):

    tdiv(class = "marketplace-card-main"):

      span(class = "marketplace-icon"):
        text providerGlyph(
          nodeText(
            preset,
            "id"
          )
        )

      tdiv:

        strong:
          text name

        if model.len > 0:

          span(class = "marketplace-model"):
            text model

        else:

          span(class = "marketplace-model"):
            text "Local endpoint"

    p:
      text description

    tdiv(class = "marketplace-card-footer"):

      if nodeBool(
           preset,
           "requires_api_key"
         ):

        span(class = "plugin-chip"):
          text "API key"

      else:

        span(class = "plugin-chip quiet"):
          text "Local"

      button(
        class = "plugin-add-small",
        disabled = state.extensionBusy,
        title = "Configure provider",
        `aria-label` = "Configure provider"
      ):

        icon("plus", 16)

        proc onclick(
          event: Event,
          node: VNode
        ) =

          state.connectionName =
            name

          state.connectionBackend =
            nodeText(
              preset,
              "backend"
            )

          state.connectionModel =
            model

          state.connectionUrl =
            nodeText(
              preset,
              "url"
            )

          state.connectionKey =
            ""

          resetConnectionOptions(state)

          state.pluginSection =
            "add"

          redraw(kxi)


proc renderPublicProviders(state: AppState): VNode =
  result = buildHtml(tdiv(class = "plugin-content-section")):
    tdiv(class = "plugin-section-heading"):
      tdiv:
        h3:
          text "Available providers"
        p:
          text "Connect a model provider."
    if not state.extensionCatalog.hasKey("provider_presets"):
      tdiv(class = "plugin-empty"):
        text "No provider presets are available."
    else:
      tdiv(class = "marketplace-grid"):
        for preset in state.extensionCatalog["provider_presets"]:
          if matchesSearch(state, nodeText(preset, "name"), nodeText(preset, "description"),
              nodeText(preset, "recommended_model")):
            renderProviderPreset(state, preset)


# The personal resource whose removal is being confirmed (one at a time), as in Skills.
var confirmRemove = ""


proc renderResourceActions(
  state: AppState,
  item: JsonNode
): VNode =

  result = buildHtml(
    tdiv(class = "personal-resource-actions")
  ):

    if nodeText(
         item,
         "kind"
       ) == "model":

      button(
        class = "plugin-action-button",
        disabled = state.extensionBusy
      ):

        text "Use"

        proc onclick(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "select",
            %*{
              "model_id":
                nodeText(
                  item,
                  "id"
                ),

              "dataset_id":
                selection(
                  state,
                  "dataset_id"
                )
            }
          )

      button(class = "plugin-action-button", disabled = state.extensionBusy):
        text "Settings"
        proc onclick(event: Event, node: VNode) =
          state.loadConnectionOptions(item)
          setPluginSection(state, "limits")

      button(
        class = "plugin-action-button",
        disabled = state.extensionBusy
      ):

        text "Test"

        proc onclick(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "probe",
            %*{
              "id":
                nodeText(
                  item,
                  "id"
                )
            }
          )

    elif nodeText(
           item,
           "purpose"
         ) == "rag":

      button(
        class = "plugin-action-button",
        disabled = state.extensionBusy
      ):

        text "Use"

        proc onclick(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "select",
            %*{
              "model_id":
                selection(
                  state,
                  "model_id"
                ),

              "dataset_id":
                nodeText(
                  item,
                  "id"
                )
            }
          )

    elif nodeText(
           item,
           "purpose"
         ) == "training":

      button(
        class = "plugin-action-button",
        disabled = state.extensionBusy
      ):

        text "Export"

        proc onclick(
          event: Event,
          node: VNode
        ) =

          discard changeExtension(
            state,
            "export_dataset",
            %*{
              "id":
                nodeText(
                  item,
                  "id"
                )
            }
          )

    let id = nodeText(item, "id")
    if confirmRemove == id:
      let name = nodeText(item, "name")
      button(class = "plugin-action-button danger", disabled = state.extensionBusy,
             `aria-label` = cstring("Remove " & name)):
        text "Remove " & name
        proc onclick(event: Event, node: VNode) =
          confirmRemove = ""
          discard changeExtension(state, "delete", %*{"id": id})
      button(class = "plugin-action-button", disabled = state.extensionBusy):
        text "Keep"
        proc onclick(event: Event, node: VNode) = confirmRemove = ""
    else:
      button(
        class = "plugin-action-button danger",
        disabled = state.extensionBusy
      ):

        text "Remove"

        # Removal is permanent, so the first click only asks, naming what goes.
        proc onclick(
          event: Event,
          node: VNode
        ) =

          confirmRemove = id


proc renderPersonal(
  state: AppState
): VNode =

  result = buildHtml(
    tdiv(class = "plugin-content-section")
  ):

    tdiv(class = "plugin-section-heading"):

      tdiv:

        h3:
          text "Personal"

        p:
          text "Your models and datasets."

    renderCurrentSelection(
      state
    )

    if arrayLength(state, "specialist_roles") > 0:
      renderSpecialistModels(
        state
      )

    tdiv(class = "personal-resource-list"):

      var visible =
        0

      for row in
          state.extensionCatalog[
            "resources"
          ]:

        let
          item = row
          # Versions of one dataset share a name, so a versioned dataset is named with its version.
          name =
            if nodeText(item, "kind") == "dataset": datasetTitle(item)
            else: nodeText(item, "name")

        if matchesSearch(
             state,
             name,
             nodeText(
               item,
               "kind"
             ),
             nodeText(
               item,
               "backend"
             ),
             nodeText(
               item,
               "state"
             )
           ):

          inc visible

          tdiv(class = "personal-resource-row"):

            span(class = "plugin-icon"):
              text resourceGlyph(
                item
              )

            tdiv(class = "personal-resource-copy"):

              strong:
                text name

              span:
                text (
                  nodeText(
                    item,
                    "kind"
                  ) &
                  " · " &
                  nodeText(
                    item,
                    "state"
                  )
                )

              if nodeText(item, "kind") == "dataset":
                span(class = "resource-version"):
                  text versionLabel(state.extensionCatalog, item)

            renderResourceActions(
              state,
              item
            )

      if visible == 0:

        tdiv(class = "plugin-empty"):

          strong:
            text "Nothing here yet"

          p:
            text "Add a model provider, a local model or a dataset."


proc connectionPresetId(
  state: AppState
): string =

  if state.extensionCatalog == nil or
     state.extensionCatalog.kind != JObject or
     not state.extensionCatalog.hasKey(
       "connection_presets"
     ):

    return ""

  for row in
      state.extensionCatalog[
        "connection_presets"
      ]:

    if nodeText(
         row,
         "backend"
       ) != state.connectionBackend:

      continue

    if nodeText(
         row,
         "model"
       ) != state.connectionModel:

      continue

    if state.connectionBackend == "http" and
       nodeText(
         row,
         "url"
       ) != state.connectionUrl:

      continue

    if state.connectionBackend == "http" and
       nodeText(
         row,
         "api_format"
       ) != state.connectionApiFormat:

      continue

    return nodeText(
      row,
      "id"
    )

  return ""


proc applyConnectionPreset(
  state: AppState,
  presetId: string
) =

  if presetId.len == 0:
    return

  if state.extensionCatalog == nil or
     state.extensionCatalog.kind != JObject or
     not state.extensionCatalog.hasKey(
       "connection_presets"
     ):

    return

  for row in
      state.extensionCatalog[
        "connection_presets"
      ]:

    if nodeText(
         row,
         "id"
       ) != presetId:

      continue

    state.connectionName =
      nodeText(
        row,
        "name"
      )

    state.connectionBackend =
      nodeText(
        row,
        "backend"
      )

    state.connectionModel =
      nodeText(
        row,
        "model"
      )

    state.connectionUrl =
      nodeText(
        row,
        "url"
      )

    state.connectionApiFormat =
      nodeText(
        row,
        "api_format"
      )

    state.connectionProviderId =
      ""

    # Never carry a credential from one provider
    # selection into another provider selection.
    state.connectionKey =
      ""

    resetConnectionOptions(state)

    redraw(kxi)

    return


proc connectionIsPlainHttp(
  state: AppState
): bool =

  let url =
    state.connectionUrl.strip().toLowerAscii()

  return state.connectionBackend == "http" and
    url.startsWith("http://") and
    not url.startsWith("http://127.0.0.1:") and
    not url.startsWith("http://127.0.0.1/")


proc connectionUsesMessagesApi(
  state: AppState
): bool =

  if state.connectionBackend != "http":
    return false

  if state.connectionApiFormat.len > 0:
    return state.connectionApiFormat == "anthropic"

  let base =
    state.connectionUrl.strip().strip(
      leading = false,
      trailing = true,
      chars = {'/'}
    )

  return base == "https://api.anthropic.com" or
    base == "https://api.anthropic.com/v1"


proc connectionRequiresCredential(
  state: AppState
): bool =

  let presetId =
    connectionPresetId(
      state
    )

  if presetId.len > 0 and
     state.extensionCatalog != nil and
     state.extensionCatalog.hasKey(
       "connection_presets"
     ):

    for row in
        state.extensionCatalog[
          "connection_presets"
        ]:

      if nodeText(
           row,
           "id"
         ) == presetId:

        return nodeBool(
          row,
          "requires_api_key"
        )

  if state.connectionBackend in [
    "pi",
    "opencode"
  ]:

    return true

  if state.connectionBackend == "http":

    return not (
      state.connectionUrl.startsWith(
        "http://127.0.0.1:"
      )
    )

  return false


proc connectionCredentialLabel(
  state: AppState
): string =

  let presetId =
    connectionPresetId(
      state
    )

  if presetId.len > 0 and
     state.extensionCatalog != nil and
     state.extensionCatalog.hasKey(
       "connection_presets"
     ):

    for row in
        state.extensionCatalog[
          "connection_presets"
        ]:

      if nodeText(
           row,
           "id"
         ) == presetId:

        let label =
          nodeText(
            row,
            "credential_label"
          )

        if label.len > 0:
          return label

  return "Provider API key"


proc localSourceLabel(id: string): string =
  case id
  of "store": "Model store"
  of "folder": "Folder on the AI server"
  else: "Installed model"

proc offeredLocalSources(catalog: JsonNode): seq[string] =
  ## The sources this server has (owner direction 6 Dec 2026); an older server lists none, so only installed models.
  result = @["profile"]
  if catalog.kind == JObject and catalog.hasKey("local_sources") and catalog["local_sources"].kind == JArray:
    for row in catalog["local_sources"]:
      let id = nodeText(row, "id")
      if id in ["store", "folder"] and nodeBool(row, "available") and id notin result:
        result.add id

proc fieldClass(state: AppState, field: string, wide = true): cstring =
  let base = if wide: "plugin-field plugin-field-wide" else: "plugin-field"
  if state.extensionErrorField == field: cstring(base & " field-invalid") else: cstring(base)

proc clearFieldError(state: AppState, fields: openArray[string]) =
  if state.extensionErrorField in fields:
    state.extensionErrorField = ""
    state.extensionError = ""

proc renderLocalSourceSelect(state: AppState): VNode =
  let sources = offeredLocalSources(state.extensionCatalog)
  let current = if state.connectionSource in sources: state.connectionSource else: "profile"
  result = buildHtml(tdiv(class = fieldClass(state, "source"))):
    label(`for` = "connectionSource"): text "Model source"
    select(id = "connectionSource", class = "plugin-select", `aria-label` = "Model source",
           `aria-invalid` = (if state.extensionErrorField == "source": cstring"true" else: cstring"false"),
           value = cstring(current)):
      for id in sources:
        option(value = cstring(id), selected = id == current): text localSourceLabel(id)
      proc onchange(event: Event, node: VNode) =
        state.connectionSource = $node.value
        state.connectionModel = ""
        state.connectionStoreVersion = 0
        clearFieldError(state, ["source", "model", "store_version"])
        redraw(kxi)
    tdiv(class = "plugin-field-hint plugin-field-wide"):
      case current
      of "store": text "A model from the operator's model store, checked file by file before it loads."
      of "folder": text "A model folder on the AI server, inside a folder the operator allows. Custom code is refused."
      else: text "A model the operator installed. For Ollama, LM Studio, vLLM or a model server on a virtual " &
                 "machine, choose Direct model API."

proc storeUnavailable(catalog: JsonNode): bool =
  ## The server has a model store but could not reach it (live 8 Dec 2026: its VM was off and the form showed an
  ## empty list with no reason).
  if catalog.kind == JObject and catalog.hasKey("local_sources") and catalog["local_sources"].kind == JArray:
    for row in catalog["local_sources"]:
      if nodeText(row, "id") == "store" and nodeText(row, "state") == "unavailable":
        return true

proc renderStoreModelSelect(state: AppState): VNode =
  ## The store model of a new connection: a button naming the choice; it opens the searchable picker (owner
  ## direction 8 Dec 2026: a pop-up and searchable table instead of a dropdown, for the store's many models).
  let entries = storeEntries(state.extensionCatalog)
  let chosen = findEntry(entries, state.connectionModel)
  result = buildHtml(tdiv(class = fieldClass(state, "model"))):
    label(`for` = "connectionStoreModel"): text "Store model"
    button(id = "connectionStoreModel", class = "plugin-select store-picker-field", `aria-haspopup` = "dialog",
           `aria-label` = "Store model",
           `aria-invalid` = (if state.extensionErrorField == "model": cstring"true" else: cstring"false"),
           disabled = entries.len == 0):
      if chosen >= 0:
        span(class = "store-picker-field-name"): text entries[chosen].name
        span(class = "store-picker-field-meta"):
          text kindLabel(entries[chosen]) & " · v" & $entries[chosen].version
      else:
        span(class = "store-picker-field-placeholder"): text "Choose a store model"
      icon("search", 14)
      proc onclick(event: Event, node: VNode) =
        openStorePicker("Choose a store model", "connectionStoreModel", state.connectionModel, "Choose",
          proc(entry: StoreEntry) =
            state.connectionModel = entry.name
            state.connectionStoreVersion = entry.version
            clearFieldError(state, ["model", "store_version"])
            redraw(kxi))
    if storeUnavailable(state.extensionCatalog):
      tdiv(class = "plugin-field-hint plugin-field-warning", role = "status"):
        text "The model store is not reachable right now, so no store models are listed. Try again when it is back."

proc renderModelFolderField(state: AppState): VNode =
  result = buildHtml(tdiv(class = fieldClass(state, "model"))):
    label(`for` = "connectionFolder"): text "Model folder on the AI server"
    input(id = "connectionFolder", `type` = "text", `aria-label` = "Model folder on the AI server",
          `aria-invalid` = (if state.extensionErrorField == "model": cstring"true" else: cstring"false"),
          value = cstring(state.connectionModel), placeholder = "Path inside a folder the operator allows"):
      proc oninput(event: Event, node: VNode) =
        state.connectionModel = $node.value
        clearFieldError(state, ["model"])
        redraw(kxi)

proc renderConnectionForm(
  state: AppState
): VNode =

  let
    presetId =
      connectionPresetId(
        state
      )

    credentialRequired =
      connectionRequiresCredential(
        state
      )

    credentialLabel =
      connectionCredentialLabel(
        state
      )

    missingCredential =
      credentialRequired and
      state.connectionKey
        .strip()
        .len == 0

  result = buildHtml(
    tdiv(class = "plugin-setup")
  ):

    tdiv(class = "plugin-setup-header"):

      button(
        class = "plugin-back-button",
        title = "Back to providers",
        `aria-label` = "Back to providers"
      ):

        icon("back", 16)

        proc onclick(
          event: Event,
          node: VNode
        ) =

          setPluginSection(
            state,
            "public"
          )

      tdiv:

        h3:
          text "Add model connection"

        p:
          text "Choose a known provider path or configure one manually."

    tdiv(class = "plugin-setup-card"):

      tdiv(class = "plugin-provider-callout"):

        strong:
          text "Provider path"

        span:
          text "Pi and OpenCode run in a sandbox and use your provider's key."

      tdiv(class = "plugin-form-grid"):

        tdiv(class = "plugin-field plugin-field-wide"):

          label:
            text "Connection preset"

          select(
            class = "plugin-select",
            `aria-label` = "Connection preset",
            value = cstring(
              presetId
            )
          ):

            option(
              value = "",
              selected =
                presetId.len == 0
            ):
              text "Custom / manual"

            if state.extensionCatalog != nil and
               state.extensionCatalog.hasKey(
                 "connection_presets"
               ):

              for row in
                  state.extensionCatalog[
                    "connection_presets"
                  ]:

                let preset =
                  row

                option(
                  value = cstring(
                    nodeText(
                      preset,
                      "id"
                    )
                  ),
                  selected =
                    nodeText(
                      preset,
                      "id"
                    ) == presetId
                ):

                  text nodeText(
                    preset,
                    "name"
                  )

            proc onchange(
              event: Event,
              node: VNode
            ) =

              let selected =
                $node.value

              if selected.len > 0:

                applyConnectionPreset(
                  state,
                  selected
                )

        textField(
          "Name",
          state.connectionName,
          proc(value: string) =
            state.connectionName =
              value,
          placeholder =
            "Connection name"
        )

        tdiv(class = "plugin-field"):

          label:
            text "Connection type"

          select(
            class = "plugin-select",
            `aria-label` = "Connection type",
            value = cstring(
              state.connectionBackend
            )
          ):

            option(value = ""):
              text "Choose connection type"

            option(value = "http"):
              text "Direct model API"

            option(value = "local"):
              text "Installed local model"

            for row in
                state.extensionCatalog[
                  "harnesses"
                ]:

              if nodeBool(
                   row,
                   "available"
                 ):

                let harnessId =
                  nodeText(
                    row,
                    "id"
                  )

                option(
                  value = cstring(
                    harnessId
                  )
                ):

                  if harnessId == "pi":
                    text "Pi"
                  elif harnessId == "opencode":
                    text "OpenCode"
                  else:
                    text harnessId

            proc onchange(
              event: Event,
              node: VNode
            ) =

              state.connectionBackend =
                $node.value

              state.connectionKey = ""
              state.connectionSource = ""
              state.connectionStoreVersion = 0
              resetConnectionOptions(state)

              redraw(kxi)

        if state.connectionBackend == "local":
          renderLocalSourceSelect(state)

        if state.connectionBackend == "local" and state.connectionSource == "store":
          renderStoreModelSelect(state)

        elif state.connectionBackend == "local" and state.connectionSource == "folder":
          renderModelFolderField(state)

        elif state.connectionBackend == "local":

          tdiv(class = "plugin-field plugin-field-wide"):

            label:
              text "Installed model"

            select(
              class = "plugin-select",
              `aria-label` = "Installed model",
              value = cstring(
                state.connectionModel
              )
            ):

              option(value = ""):
                text "Choose installed model"

              for row in
                  state.extensionCatalog[
                    "local_profiles"
                  ]:

                option(
                  value = cstring(
                    nodeText(
                      row,
                      "id"
                    )
                  )
                ):

                  text nodeText(
                    row,
                    "id"
                  )

              proc onchange(
                event: Event,
                node: VNode
              ) =

                state.connectionModel =
                  $node.value

                if reasoningEffortsFor(state.extensionCatalog, state.connectionBackend,
                    state.connectionModel, state.connectionUrl).len == 0:
                  state.connectionReasoning = ""
                redraw(kxi)

        else:

          tdiv(class = (if state.extensionErrorField == "model": cstring"plugin-field field-invalid"
                        else: cstring"plugin-field")):

            label(`for` = "connectionModel"):
              text "Model identifier"

            input(
              id = "connectionModel",
              `type` = "text",
              `aria-invalid` = (if state.extensionErrorField == "model": cstring"true" else: cstring"false"),
              `aria-describedby` = "connectionModelHint",
              value = cstring(
                state.connectionModel
              ),
              placeholder =
                if state.connectionBackend in [
                  "pi",
                  "opencode"
                ]:
                  cstring(HarnessExample)
                else:
                  cstring"Provider model identifier"
            ):

              proc oninput(
                event: Event,
                node: VNode
              ) =

                let previousProvider = state.connectionModel.split('/')[0]
                let nextModel = $node.value
                if state.connectionBackend in ["pi", "opencode"] and
                   previousProvider != nextModel.split('/')[0]:
                  state.connectionKey = ""
                  resetConnectionOptions(state)
                state.connectionModel =
                  nextModel
                if state.extensionErrorField == "model":
                  state.extensionErrorField = ""
                  state.extensionError = ""
                if reasoningEffortsFor(state.extensionCatalog, state.connectionBackend,
                    state.connectionModel, state.connectionUrl).len == 0:
                  state.connectionReasoning = ""
                redraw(kxi)

          if state.connectionBackend in [
            "pi",
            "opencode"
          ]:

            tdiv(class = "plugin-field-hint", id = "connectionModelHint"):

              text "Write provider/model: the provider your key belongs to, a slash, then its model, for " &
                   "example " & HarnessExample & " or groq/openai/gpt-oss-120b."

        if state.connectionBackend == "http":

          tdiv(class = "plugin-field plugin-field-wide"):

            label:
              text "API base URL"

            input(
              `type` = "text",
              value = cstring(
                state.connectionUrl
              ),
              placeholder =
                "https://provider.example/v1"
            ):

              proc oninput(
                event: Event,
                node: VNode
              ) =

                state.connectionUrl =
                  $node.value

                state.connectionKey = ""
                resetConnectionOptions(state)
                redraw(kxi)

          if connectionIsPlainHttp(state):

            tdiv(class = "plugin-field-hint plugin-field-warning"):
              text "Unencrypted: the API key and every prompt travel in plain text. Use only for testing with non-sensitive data, and only if the server administrator has allowed this exact address."

          tdiv(class = "plugin-field"):

            label:
              text "Provider ID (optional)"

            input(
              `type` = "text",
              value = cstring(
                state.connectionProviderId
              ),
              placeholder =
                "e.g. 9router"
            ):

              proc oninput(
                event: Event,
                node: VNode
              ) =

                state.connectionProviderId =
                  $node.value

                redraw(kxi)

        if state.connectionBackend == "http":

          tdiv(class = "plugin-field plugin-field-wide"):

            label:
              text "API protocol"

            select(
              class = "plugin-select",
              `aria-label` = "API protocol",
              value = cstring(
                state.connectionApiFormat
              )
            ):

              option(value = ""):
                text "Detect from URL"

              option(value = "anthropic"):
                text "Anthropic Messages API"

              option(value = "openai"):
                text "OpenAI-compatible chat completions"

              proc onchange(
                event: Event,
                node: VNode
              ) =

                state.connectionApiFormat =
                  $node.value

                resetConnectionOptions(state)
                redraw(kxi)

            tdiv(class = "plugin-field-hint"):
              text "Choose Anthropic Messages API for gateways that serve Claude in Anthropic's format."

        if state.connectionBackend in [
          "http",
          "pi",
          "opencode"
        ]:

          tdiv(class = "plugin-field plugin-field-wide"):

            label:

              if credentialRequired:
                text credentialLabel & " · required"
              else:
                text credentialLabel & " · optional"

            input(
              `type` = "password",
              value = cstring(
                state.connectionKey
              ),
              placeholder =
                if credentialRequired:
                  cstring"Paste provider API key"
                else:
                  cstring"No credential required"
            ):

              proc oninput(
                event: Event,
                node: VNode
              ) =

                state.connectionKey =
                  $node.value

                redraw(kxi)

            tdiv(class = "plugin-field-hint"):

              if state.connectionBackend == "pi":

                text "Only this key is given to Pi, inside its sandbox."

              elif state.connectionBackend == "opencode":

                text "Only this key is given to OpenCode, inside its sandbox. Your own OpenCode login is not used."

              elif credentialRequired:

                text "Stored encrypted for your account only, and never shown again."

              else:

                text "Local servers usually need no key."

      if connectionUsesMessagesApi(state):

        tdiv(class = "plugin-setup-card"):

          h4:
            text "Available models"

          tdiv(class = "plugin-form-grid"):

            tdiv(class = "plugin-field plugin-field-wide"):

              label:
                text "Model"

              if state.connectionModelChoices.len > 0:

                select(
                  class = "plugin-select",
                  `aria-label` = "Model",
                  value = cstring(
                    state.connectionModel
                  )
                ):

                  for choice in state.connectionModelChoices:

                    option(
                      value = cstring(choice.id),
                      selected = choice.id == state.connectionModel
                    ):
                      text choice.name & "  ·  " & choice.id

                  proc onchange(
                    event: Event,
                    node: VNode
                  ) =

                    state.connectionModel =
                      $node.value

                    redraw(kxi)

              else:

                tdiv(class = "plugin-field-hint"):
                  text "Paste the API key, then load the models it can use."

            button(
              class = "plugin-action-button",
              disabled =
                state.extensionBusy or
                state.connectionKey.strip().len == 0
            ):

              text "Load models"

              proc onclick(
                event: Event,
                node: VNode
              ) =

                discard loadProviderModels(state)

      tdiv(class = "plugin-setup-card"):
        h4: text "Model settings"
        renderUsageControls(state)

      if missingCredential:

        tdiv(class = "plugin-credential-warning"):

          strong:
            text "Credential required"

          span:
            text "Enter the API key to save this provider."

      tdiv(class = "plugin-form-footer"):

        tdiv:

          strong:
            text "Approval stays with you"

          span:
            text "The model only suggests actions; changes still need your approval."

        button(
          class = "plugin-primary",
          disabled =
            state.extensionBusy or
            missingCredential
        ):

          if state.extensionBusy:
            text "Saving…"
          else:
            text "Save connection"

          proc onclick(
            event: Event,
            node: VNode
          ) =

            discard saveConnectionOptions(state)


proc renderLocalModelUpload(
  state: AppState
): VNode =

  result = buildHtml(
    tdiv(class = "data-card")
  ):

    tdiv(class = "data-card-heading"):

      span(class = "plugin-icon"):
        text "AI"

      tdiv:

        strong:
          text "Local model"

        span:
          text "Transformers + safetensors"

    p:
      text "Upload a model folder. Folders with custom code are refused."

    tdiv(class = "file-surface"):

      input(
        id = "modelFiles",
        `type` = "file",
        multiple = "multiple",
        webkitdirectory = ""
      )

      span:
        text "Choose model folder"

    button(
      class = "plugin-secondary",
      disabled = state.extensionBusy
    ):

      text "Upload"

      proc onclick(
        event: Event,
        node: VNode
      ) =

        discard uploadUserModel(
          state
        )


proc renderDatasetTransform(state: AppState): VNode =
  ## The optional Lua entry point: reshape the chosen file's JSON rows before admission.
  ## The script runs in the AI service's isolated worker, never in the browser.
  let preview = state.datasetTransformPreview
  result = buildHtml(section(class = "dataset-api dataset-transform")):
    # Open state lives in AppState: a notice above re-creates these nodes on every save or error.
    button(class = "dataset-transform-toggle", `aria-label` = "Transform rows with Lua",
           `aria-expanded` = cstring($state.datasetTransformOpen)):
      text "Transform rows with Lua"
      proc onclick(event: Event, node: VNode) =
        state.datasetTransformOpen = not state.datasetTransformOpen
    if state.datasetTransformOpen:
      tdiv(class = "dataset-api-body"):
        p(class = "dataset-transform-note"):
          text "The script gets each JSON line as row. Return a table to keep it, or nil to drop it."
        tdiv(class = "plugin-field"):
          label(`for` = "datasetScript"): text "Lua script"
          textarea(id = "datasetScript", class = "workflow-target dataset-script", rows = "8",
                   spellcheck = "false", `aria-label` = "Lua script",
                   value = cstring(if state.datasetScript.len > 0: state.datasetScript else: starterScript)):
            proc oninput(event: Event, node: VNode) = changeDatasetScript(state, $node.value)
        tdiv(class = "learning-actions"):
          button(class = "plugin-secondary", disabled = state.extensionBusy):
            text "Preview"
            proc onclick(event: Event, node: VNode) =
              if state.datasetScript.len == 0: state.datasetScript = starterScript
              discard previewDatasetTransform(state)
          button(class = "plugin-secondary", disabled = state.extensionBusy or not state.datasetTransformPreviewed):
            text "Apply and upload"
            proc onclick(event: Event, node: VNode) = discard applyDatasetTransform(state)
        if state.datasetTransformPreviewed:
          section(class = "dataset-transform-preview", `aria-label` = "Transform preview"):
            p(class = "dataset-transform-note", role = "status"):
              text $preview.outputRows & " of " & $preview.inputRows & " rows kept · " & $preview.elapsedMs & " ms"
            p(class = "dataset-transform-note"): text isolationLabel(preview)
            ol(class = "dataset-transform-rows"):
              for row in preview.rows:
                li: code: text row


proc renderCrawlSiteList(state: AppState, sites: seq[CrawlSite]): VNode =
  result = buildHtml(ul(class = "dataset-crawl-sites", `aria-label` = "Your crawl sites")):
    for site in sites:
      let origin = site.origin
      li:
        span(class = "dataset-crawl-site"): text origin
        if not site.managed:
          button(class = "dataset-crawl-remove", disabled = state.extensionBusy,
                 `aria-label` = cstring("Remove " & origin)):
            text "Remove"
            proc onclick(event: Event, node: VNode) =
              discard removeCrawlSite(state, origin)


proc renderCrawlSiteForm(state: AppState): VNode =
  ## Adds a site for this user; the AI service checks it and keeps it encrypted.
  result = buildHtml(tdiv(class = "plugin-field dataset-crawl-add")):
    label(`for` = "datasetCrawlNewSite"): text "Add site"
    input(id = "datasetCrawlNewSite", `type` = "url", placeholder = "https://docs.example.org",
          value = cstring(state.datasetCrawlNewSite), spellcheck = "false"):
      proc oninput(event: Event, node: VNode) = state.datasetCrawlNewSite = $node.value
    button(class = "plugin-secondary", disabled = state.extensionBusy or
           siteToAdd(state.datasetCrawlNewSite).len == 0):
      text "Add"
      proc onclick(event: Event, node: VNode) =
        discard addCrawlSite(state)


proc renderDatasetCrawl(state: AppState): VNode =
  ## Reads pages of one of this user's crawl sites into reference knowledge.
  ## The AI service fetches the pages; the browser only chooses where to start.
  let sites = crawlSites(state.extensionCatalog)
  let origins = siteOrigins(sites)
  let start = if state.datasetCrawlUrl.len > 0: state.datasetCrawlUrl
              elif origins.len > 0: origins[0] & "/"
              else: ""
  let inside = crawlSiteOf(start, origins).len > 0
  result = buildHtml(section(class = "dataset-api dataset-crawl")):
    # Open state lives in AppState: a notice above re-creates these nodes on every save or error.
    button(class = "dataset-transform-toggle", `aria-label` = "Crawl a site",
           `aria-expanded` = cstring($state.datasetCrawlOpen)):
      text "Crawl a site"
      proc onclick(event: Event, node: VNode) =
        state.datasetCrawlOpen = not state.datasetCrawlOpen
    if state.datasetCrawlOpen:
      tdiv(class = "dataset-api-body"):
        p(class = "dataset-transform-note"):
          text "Saves up to 25 pages beneath the start page as reference knowledge. " &
            "Janus also reads your sites on its own, at most once a day, when it has no passage for a question."
        if sites.len > 0:
          renderCrawlSiteList(state, sites)
        if siteRegistrationOpen(state.extensionCatalog):
          renderCrawlSiteForm(state)
        if sites.len > 0:
          tdiv(class = "plugin-field"):
            label(`for` = "datasetCrawlUrl"): text "Start page"
            input(id = "datasetCrawlUrl", `type` = "url", `aria-label` = "Start page", value = cstring(start),
                  spellcheck = "false"):
              proc oninput(event: Event, node: VNode) = state.datasetCrawlUrl = $node.value
          if not inside:
            p(class = "dataset-transform-note", role = "alert"):
              text "Choose a page on one of your sites."
          button(class = "plugin-secondary", disabled = state.extensionBusy or not inside):
            text "Crawl and save"
            proc onclick(event: Event, node: VNode) =
              state.datasetCrawlUrl = start
              discard crawlSite(state)


proc renderDatasetManager(
  state: AppState
): VNode =

  result = buildHtml(
    tdiv(class = "data-card")
  ):

    tdiv(class = "data-card-heading"):

      span(class = "plugin-icon"):
        text "D"

      tdiv:

        strong:
          text "Dataset"

        span:
          text "RAG or reviewed training data"

    textField(
      "Name",
      state.datasetName,
      proc(value: string) =
        state.datasetName =
          value,
      placeholder =
        "Dataset name"
    )

    textField(
      "Source / provenance",
      state.datasetSource,
      proc(value: string) =
        state.datasetSource =
          value,
      placeholder =
        "Owned documentation"
    )

    textField(
      "License / permission",
      state.datasetLicense,
      proc(value: string) =
        state.datasetLicense =
          value,
      placeholder =
        "Internal / owned"
    )

    tdiv(class = "plugin-field"):

      label:
        text "Purpose"

      select(
        class = "plugin-select",
        `aria-label` = "Purpose",
        value = cstring(
          state.datasetPurpose
        )
      ):

        option(value = ""):
          text "Choose purpose"

        option(value = "rag"):
          text "Reference documents (RAG)"

        option(value = "training"):
          text "Reviewed training examples"

        proc onchange(
          event: Event,
          node: VNode
        ) =

          state.datasetPurpose =
            $node.value
          state.datasetReplaces = ""
          syncDatasetFilePicker(state)

    tdiv(class = "plugin-field"):

      label:
        text "Upload as"

      select(
        class = "plugin-select",
        `aria-label` = "Upload as",
        value = cstring(validReplacement(state.extensionCatalog, state.datasetPurpose, state.datasetReplaces))
      ):

        option(value = ""):
          text "New dataset"

        for choice in replaceableDatasets(state.extensionCatalog, state.datasetPurpose):
          option(
            value = cstring(choice.id),
            selected = choice.id == state.datasetReplaces
          ):
            text "New version of " & choice.label

        proc onchange(
          event: Event,
          node: VNode
        ) =

          state.datasetReplaces =
            $node.value

    # The accepted types follow the purpose through syncDatasetFilePicker, never through
    # a re-rendered attribute, so a chosen file survives every redraw.
    input(
      id = "datasetFile",
      class = "dataset-file",
      `type` = "file",
      accept = cstring(datasetFileAccept(""))
    )

    label(class = "dataset-review"):

      input(
        `type` = "checkbox",
        checked =
          state.datasetReviewed
      ):

        proc onchange(
          event: Event,
          node: VNode
        ) =

          state.datasetReviewed =
            not state.datasetReviewed

      span:
        text "Reviewed, sanitized, and permitted for use."

    button(
      class = "plugin-secondary",
      disabled = state.extensionBusy
    ):

      text "Upload dataset"

      proc onclick(
        event: Event,
        node: VNode
      ) =

        discard saveDatasetFile(
          state
        )

    if transformAvailable(state.extensionCatalog):
      renderDatasetTransform(state)

    if crawlSites(state.extensionCatalog).len > 0 or siteRegistrationOpen(state.extensionCatalog):
      renderDatasetCrawl(state)

    details(class = "dataset-api"):

      summary(role = "button", `aria-label` = "Import from API"):
        text "Import from API"

      tdiv(class = "dataset-api-body"):

        textField(
          "Dataset API URL",
          state.datasetText,
          proc(value: string) =
            state.datasetText =
              value,
          placeholder =
            "https://..."
        )

        textField(
          "API key",
          state.datasetApiKey,
          proc(value: string) =
            state.datasetApiKey =
              value,
          secret = true,
          placeholder =
            "Optional"
        )

        button(
          class = "plugin-secondary",
          disabled = state.extensionBusy
        ):

          text "Import"

          proc onclick(
            event: Event,
            node: VNode
          ) =

            discard changeExtension(
              state,
              "dataset_url",
              %*{
                "url":
                  state.datasetText,

                "name":
                  state.datasetName,

                "license":
                  state.datasetLicense,

                "purpose":
                  state.datasetPurpose,

                "reviewed":
                  state.datasetReviewed,

                "api_key":
                  state.datasetApiKey,

                "replaces":
                  validReplacement(state.extensionCatalog, state.datasetPurpose, state.datasetReplaces)
              }
            )


proc renderDataAutomation(
  state: AppState
): VNode =
  ## Your own local models and datasets. The operations Janus can run are
  ## listed once, on the capabilities documentation page (docs.html).

  result = buildHtml(
    tdiv(class = "plugin-content-section")
  ):

    tdiv(class = "plugin-section-heading"):

      tdiv:

        h3:
          text "Data & automation"

        p:
          text "Add your own local models and reference data."

    tdiv(class = "data-grid"):

      renderLocalModelUpload(
        state
      )

      renderDatasetManager(
        state
      )


proc renderMainContent(
  state: AppState
): VNode =

  result = buildHtml(
    main(class = "plugin-main")
  ):

    case state.pluginSection

    of "personal":

      renderPersonal(
        state
      )

    of "data":

      renderDataAutomation(
        state
      )

    of "add":

      renderConnectionForm(
        state
      )

    of "limits":
      renderUsageSettings(state)

    of "servers":
      renderServerLinks(state)

    else:

      renderPublicProviders(
        state
      )


proc renderConnections*(
  state: AppState
): VNode =

  result = buildHtml(
    section(
      class =
        "conversation plugin-conversation"
    )
  ):

    renderStorePicker(
      state
    )

    tdiv(class = "plugin-library-page"):

      tdiv(class = "page-header plugin-library-header"):

        tdiv:

          h2(class = "page-title"):
            text "Plugins"

          p(class = "page-description"):
            text "Models, data and services " & productName & " can use."

        tdiv(class = "plugin-header-actions"):

          tdiv(class = "plugin-search"):

            icon("search", 16)

            input(
              `type` = "search",
              placeholder = "Search plugins",
              `aria-label` = "Search plugins",
              value = cstring(
                state.pluginSearchDraft
              )
            ):

              proc oninput(
                event: Event,
                node: VNode
              ) =

                state.pluginSearchDraft =
                  $node.value

                redraw(kxi)

          button(
            class = "plugin-icon-button",
            disabled = state.extensionBusy,
            title = "Refresh connections",
            `aria-label` = "Refresh connections"
          ):

            icon("refresh", 16)

            proc onclick(
              event: Event,
              node: VNode
            ) =

              discard refreshExtensions(
                state
              )

          button(
            class = "plugin-add-button",
            disabled = state.extensionBusy
          ):

            icon("plus", 16)

            text "Add"

            proc onclick(
              event: Event,
              node: VNode
            ) =

              state.clearConnectionDraft()
              setPluginSection(
                state,
                "add"
              )

      tdiv(class = "plugin-tabs"):

        button(
          class =
            tabClass(
              state,
              "public"
            )
        ):

          text "Public"

          proc onclick(
            event: Event,
            node: VNode
          ) =

            setPluginSection(
              state,
              "public"
            )

        button(
          class =
            tabClass(
              state,
              "personal"
            )
        ):

          text "Personal"

          proc onclick(
            event: Event,
            node: VNode
          ) =

            setPluginSection(
              state,
              "personal"
            )

        button(
          class =
            tabClass(
              state,
              "data"
            )
        ):

          text "Data & automation"

          proc onclick(
            event: Event,
            node: VNode
          ) =

            setPluginSection(
              state,
              "data"
            )

        button(class = tabClass(state, "servers")):
          text "IT assets"
          proc onclick(event: Event, node: VNode) =
            setPluginSection(state, "servers")

      if state.extensionError.len > 0:

        tdiv(class = "plugin-notice error"):

          span:
            text "!"

          p:
            text state.extensionError

      elif state.toastMessage.len > 0:

        tdiv(class = "plugin-notice"):

          icon("success", 16)

          p:
            text state.toastMessage

      if state.extensionCatalog == nil:

        tdiv(class = "plugin-loading"):

          span(class = "plugin-spinner"):
            text ""

          p:
            text "Loading plugins…"

      else:

        tdiv(class = "plugin-library-layout"):

          renderInstalledRail(
            state
          )

          renderMainContent(
            state
          )
