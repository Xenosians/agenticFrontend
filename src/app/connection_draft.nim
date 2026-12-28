import types
import lua_transforms
import std/json
import ../api/connection_options

proc clearUsageDraft*(state: AppState) =
  state.connectionOptionsId = ""
  state.connectionTpm = ""
  state.connectionRpm = ""
  state.connectionMaxWait = ""
  state.connectionReasoning = ""
  state.connectionThinking = ""
  state.connectionNetworkingInference = ""
  state.connectionReferencePassages = ""
  state.connectionAnswerTokens = ""
  state.connectionTimeout = ""
  state.connectionRetries = ""
  state.connectionRetryWait = ""
  state.connectionInstructions = ""

proc answerSettings*(state: AppState): AnswerSettings =
  AnswerSettings(answerTokens: state.connectionAnswerTokens, timeout: state.connectionTimeout,
                 retries: state.connectionRetries, retryWait: state.connectionRetryWait,
                 instructions: state.connectionInstructions)

proc loadConnectionOptions*(state: AppState, item: JsonNode) =
  state.connectionOptionsId = optionText(item, "id")
  state.connectionName = optionText(item, "name")
  state.connectionBackend = optionText(item, "backend")
  state.connectionModel = optionText(item, "model")
  state.connectionUrl = optionText(item, "url")
  state.connectionTpm = optionText(item, "provider_tokens_per_minute")
  state.connectionRpm = optionText(item, "provider_requests_per_minute")
  state.connectionMaxWait = optionText(item, "admission_max_wait_seconds")
  state.connectionReasoning = optionText(item, "reasoning_effort")
  state.connectionThinking = optionText(item, "thinking_mode")
  state.connectionAnswerTokens = optionText(item, "answer_max_tokens")
  state.connectionTimeout = optionText(item, "request_timeout_seconds")
  state.connectionRetries = optionText(item, "retry_attempts")
  state.connectionRetryWait = optionText(item, "retry_wait_seconds")
  state.connectionInstructions = optionText(item, "custom_instructions")
  state.connectionApiFormat = optionText(item, "api_format")
  state.connectionProviderId = optionText(item, "provider_id")
  let saved = optionText(item, "networking_inference")
  state.connectionNetworkingInference =
    if saved in NetworkingModes: saved
    else: networkingInferenceDefault(state.extensionCatalog)
  let passages = optionText(item, "reference_passages")
  state.connectionReferencePassages =
    if passages in ReferencePassageModes: passages
    else: referencePassageDefault(state.extensionCatalog)
  state.connectionKey = ""

proc clearConnectionDraft*(state: AppState) =
  state.clearUsageDraft()
  state.connectionName = ""
  state.connectionBackend = "http"
  state.connectionModel = ""
  state.connectionSource = ""
  state.connectionStoreVersion = 0
  state.connectionUrl = ""
  state.connectionApiFormat = ""
  state.connectionProviderId = ""
  state.connectionModelChoices.setLen(0)
  state.connectionKey = ""

proc clearExtensionDrafts*(state: AppState) =
  state.clearConnectionDraft()
  state.pluginSection = "public"
  state.pluginSearchDraft = ""
  state.datasetName = ""
  state.datasetSource = ""
  state.datasetLicense = ""
  state.datasetPurpose = "rag"
  state.datasetText = ""
  state.datasetApiKey = ""
  state.datasetReviewed = false
  state.datasetReplaces = ""
  # Another account never sees this one's server link drafts or a typed secret.
  state.jiraLinkBaseUrl = ""
  state.jiraLinkEmail = ""
  state.jiraLinkApiToken = ""
  state.proxmoxLinkUrl = ""
  state.proxmoxLinkTokenId = ""
  state.proxmoxLinkSecret = ""
  state.proxmoxLinkServerName = ""
  state.proxmoxLinkCa = ""
  state.proxmoxLinkVerifyTls = true
  state.tailscaleLinkClientId = ""
  state.tailscaleLinkSecret = ""
  # Another account never sees this one's script or a preview of its rows.
  inc state.datasetTransformEpoch
  state.datasetScript = ""
  state.datasetTransformPreview = TransformPreview()
  state.datasetTransformPreviewed = false
  state.datasetTransformOpen = false
