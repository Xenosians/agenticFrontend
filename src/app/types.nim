import std/json
import workflow_request
import operations_snapshot
import run_graph
import proxmox_snapshot
import proxmox_actions
import tailnet_snapshot
import ../api/work_overview
import proxmox_health
import feedback_review
import knowledge
import learning
import workflows
import automation_board
import auto_work
import engineering
import answer_references
import skills
import lua_transforms
import chat_list
export chat_list
import appearance
export appearance

type
  AppView* = enum
    viewChat,
    viewChats,
    viewSearch,
    viewJobs,
    viewRuns,
    viewLogs,
    viewSettings,
    viewStore,
    viewPlugin,
    viewNodeBuilder,
    viewSimulator,
    viewReview,
    viewKnowledge,
    viewLearning,
    viewRunGraph,
    viewTasks,
    viewHelp

  StoreSection* = enum
    ## The three sections of the one Store page.
    storeTools, storeSkills, storePlugins

  SettingsSection* = enum
    ## The sections of the Settings page, in the order of its section list.
    settingsProfile, settingsAppearance, settingsNotifications, settingsDevices, settingsServices

  InspectorTab* = enum
    tabRun,
    tabEvents,
    tabRaw

  ComposerPanel* = enum
    cpNone,
    cpAttach,
    cpTools

  MessageRole* = enum
    mrUser,
    mrAssistant

  AuthMode* = enum
    amLogin,
    amRegister,
    amForgotPassword,
    amResetPassword,
    amVerifyEmail

  ResultCardField* = object
    label*: string
    value*: string

  ResultCardSection* = object
    kind*: string
    title*: string
    content*: string
    items*: seq[string]

  ResultCard* = object
    schema*: string
    kind*: string
    title*: string
    status*: string
    fields*: seq[ResultCardField]
    sections*: seq[ResultCardSection]

  ChatMessage* = object
    id*: int
    jobId*: string
    role*: MessageRole
    content*: string
    cards*: seq[ResultCard]
    references*: seq[AnswerReference]
    skills*: seq[AnswerSkill]
    ## A temporary password this answer's approved action saved, revealable
    ## once by its requester (identity only; the backend decides).
    handoverCredentialId*: string

  RunEvent* = object
    id*: int
    kind*: string
    message*: string

  ToolProposal* = object
    tool*: string
    arguments*: JsonNode
    approvalId*: string
    confirmationText*: string  ## destructive only: the exact name the owner must type to approve
    generated*: seq[string]    ## arguments Janus composed (not the owner's words), marked on the card

  RunState* = object
    active*: bool
    request*: string
    jobId*: string
    status*: string
    agent*: string
    tool*: string
    proposal*: ToolProposal
    decisionError*: string
    confirmTyped*: string  ## what the owner typed to confirm a destructive proposal
    observationMode*: string
    progressStage*: string
    # The agent the AI names for the current step while it works ("hub" or a
    # specialist); display only, cleared with progressStage.
    progressAgent*: string
    # Answer text streamed while the current attempt writes it (FR-080): a
    # preview only, replaced by the saved result and never kept.
    answerPreview*: string
    presentations*: seq[ResultCard]
    workflowContract*: JsonNode
    workflowContractHash*: string

  SystemState* = object
    checked*: bool
    checking*: bool
    backendConnected*: bool
    databaseDown*: bool    ## the backend answers, but says its database does not
    aiReachable*: bool
    aiHealthy*: bool
    aiReady*: bool
    integrationsError*: string
    error*: string

  ToolItem* = object
    id*: string
    name*: string
    enabled*: bool

  PluginItem* = object
    id*: string
    name*: string
    connected*: bool

  AuthSessionItem* = object
    sessionId*: string
    createdAt*: string
    lastSeenAt*: string
    expiresAt*: string
    revokedAt*: string
    userAgent*: string
    current*: bool

  AuthState* = object
    checked*: bool
    loading*: bool
    authenticated*: bool
    mode*: AuthMode
    userId*: string
    email*: string
    displayName*: string
    role*: string
    csrfToken*: string
    sessionId*: string
    expiresAt*: string
    error*: string
    notice*: string
    emailDraft*: string
    passwordDraft*: string
    displayNameDraft*: string
    newPasswordDraft*: string
    resetToken*: string
    ## The server's verification step for this browser: when another
    ## email may be sent and a masked address. Never stored in the browser.
    verificationEmailHint*: string
    verificationResendAt*: float  ## performance.now() milliseconds
    verificationSecondsLeft*: int
    verificationEpoch*: int

  AppState* = ref object
    operations*: OperationsSnapshot
    operationsBusy*, operationsLoaded*: bool
    operationsError*, operationsExpandedJob*: string
    operationsEpoch*: int
    runGraphJob*, runGraphError*: string  ## the job whose steps are open in Operations
    runGraphBusy*: bool
    runGraph*: RunGraphRead
    runGraphPage*: RunGraphPage
    runGraphEpoch*: int
    proxmox*: ProxmoxSnapshot
    proxmoxBusy*, proxmoxLoaded*: bool
    proxmoxError*: string
    proxmoxErrorReason*, proxmoxErrorMessage*: string  ## why a read failed, in the service's fixed words
    proxmoxEpoch*: int
    proxmoxActions*: seq[ProxmoxAction]
    proxmoxActionBusy*: bool
    proxmoxActionError*, proxmoxActionsError*: string  ## a refused action; an unread recent list
    proxmoxConfirming*: string  ## the action id whose confirmation is open
    proxmoxChangeGuest*: int  ## the VMID whose change dialog is open (0 = closed)
    proxmoxChangeNode*: string
    proxmoxChangeAction*: string  ## the change chosen in that dialog
    proxmoxNewGuestNode*: string  ## the node whose new-guest dialog is open ("" = closed)
    proxmoxNewVmNode*: string  ## the node whose new-VM (profile and image) dialog is open ("" = closed)
    proxmoxConfirmName*: string  ## the guest name typed for a destructive approval
    proxmoxActionEpoch*: int
    tailnet*: TailnetSnapshot
    tailnetBusy*, tailnetLoaded*: bool
    tailnetError*, tailnetErrorReason*, tailnetErrorMessage*: string  ## why a read failed, in the service's fixed words
    tailnetEpoch*: int
    proxmoxHealth*: ProxmoxHealth  ## backups and physical disks, read less often than the overview
    proxmoxHealthBusy*, proxmoxHealthLoaded*: bool
    proxmoxHealthError*, proxmoxHealthErrorReason*, proxmoxHealthErrorMessage*: string
    proxmoxHealthEpoch*: int
    reviewItems*: seq[ReviewItem]
    reviewBusy*, reviewLoaded*, reviewShowDecided*: bool
    reviewError*, reviewDeciding*: string
    reviewItemErrors*: seq[(string, string)]
    reviewReasons*: seq[(string, string)]
    reviewEpoch*: int
    knowledgeHits*: seq[KnowledgeHit]
    knowledgeBusy*, knowledgeSearched*: bool
    knowledgeError*, knowledgeQuery*, knowledgeSource*: string
    knowledgeEpoch*: int
    ## Reopened answer passages by citation locator, and the one being reopened.
    referencePassages*: seq[(string, string)]
    referenceOpening*, referenceError*, referenceErrorLocator*: string
    referenceEpoch*: int
    learningCatalog*: LearningCatalog
    learningPreflight*: LearningPreflight
    learningLoaded*, learningBusy*, learningChecking*: bool
    learningError*, learningMethod*, learningRole*, learningTuning*, learningModel*, learningDataset*: string
    learningEpoch*: int
    ## Candidate runs: the newest first, which one is being started or cancelled.
    learningRuns*: seq[LearningRun]
    learningRunsLoaded*, learningStarting*: bool
    learningReconciling*, learningRecoveryChecked*: bool
    learningCancelling*, learningRunError*: string
    learningRunsError*, learningRecoveryError*: string
    learningRunsEpoch*: int
    learningMutationEpoch*: int
    learningCheckedRequest*: JsonNode
    learningPendingRequest*: JsonNode
    ## Accepted corrections as training data: the latest preview and a save in flight.
    learningCorrections*: LearningCorrections
    learningCorrectionsLoaded*, learningCorrectionsSaving*: bool
    learningCorrectionsError*: string
    learningCorrectionsEpoch*: int
    automationWorkflows*: seq[WorkflowSummary]
    automationDraft*: WorkflowDraft
    automationPendingRun*: WorkflowPendingRun
    automationRuns*: seq[WorkflowRunRow]
    automationLoaded*, automationBusy*, automationSaving*, automationRunning*, automationDirty*: bool
    automationError*, automationNotice*, automationSelectedNode*, automationRunMessage*, automationRecoveryError*: string
    automationRunConfirmed*: bool
    automationAddCapability*, automationAddAfter*: string
    automationEpoch*: int
    ## The owner's Automation board (FR-141): the ledger, what runs next, pause/resume/undo in flight.
    automationBoard*: AutomationBoard
    automationBoardBusy*, automationBoardSending*: bool
    automationBoardError*, automationBoardNotice*, automationPauseReason*: string
    automationBoardOwnerOnly*: bool
    automationBoardEpoch*: int
    ## The owner's ticket Auto-work queue (owner, 15 Dec 2026): its switches and entries, a change in flight.
    autoWork*: AutoWorkPanel
    autoWorkLoading*, autoWorkSending*, autoWorkOwnerOnly*: bool
    autoWorkErrorText*, autoWorkNotice*, autoWorkKey*: string
    autoWorkEpoch*: int
    engineeringTopologies*: seq[TopologySummary]
    engineeringDraft*: TopologyDraft
    engineeringDrift*: DriftReport
    engineeringNetlist*: NetlistReport
    engineeringTab*, engineeringSelectedNode*, engineeringError*, engineeringNotice*: string
    engineeringNewKind*, engineeringNewName*, engineeringEdgeTarget*, engineeringEdgeRelation*: string
    engineeringNetlistText*, engineeringNetlistName*: string
    engineeringLoaded*, engineeringBusy*, engineeringSaving*, engineeringChecking*, engineeringDirty*: bool
    engineeringHasDrift*, engineeringHasNetlist*: bool
    engineeringEpoch*: int
    extensionCatalog*: JsonNode
    ## A provider returned a typed not_configured receipt; this opens the matching safe connection form.
    providerAuthPrompt*: string
    commandPaletteOpen*: bool
    commandQuery*: string
    pluginSection*: string
    pluginSearchDraft*: string
    toolStoreSearch*, pluginStoreSearch*: string
    storeSection*: StoreSection
    settingsSection*: SettingsSection
    openToolPackages*: seq[string]  ## Packages the owner opened; kept across catalog reloads.
    extensionBusy*: bool
    extensionError*: string
    extensionErrorField*: string  ## the form field a refused save names ("" = none)
    ## Tasks: the Jira ticket queue (owner decision 4 Dec 2026), its filters and the open ticket.
    ticketQueue*: TicketQueue
    ticketQueueLoaded*, ticketQueueBusy*: bool
    ticketQueueError*, ticketStatusFilter*, ticketProjectFilter*, openTicketKey*: string
    ## "Work on it" (owner decision 4 Dec 2026): the plan Janus drafted for one ticket, its editable request
    workPlan*: WorkPlan
    workPlanKey*, workPlanError*, workPlanRequest*: string
    workPlanBusy*: bool
    ## IT assets: the inventory above the server connections (owner decision 4 Dec 2026).
    assetInventory*: AssetInventory
    assetInventoryLoaded*, assetInventoryBusy*: bool
    assetInventoryError*, assetTextFilter*, assetStatusFilter*: string
    connectionName*: string
    connectionBackend*: string
    connectionModel*: string
    ## Where an installed local model's weights come from: profile, store or folder (6 Dec 2026).
    connectionSource*: string
    connectionStoreVersion*: int
    connectionUrl*: string
    connectionKey*: string
    connectionOptionsId*: string
    connectionTpm*: string
    connectionRpm*: string
    connectionMaxWait*: string
    connectionReasoning*: string
    connectionThinking*: string
    connectionAnswerTokens*: string
    connectionTimeout*: string
    connectionRetries*: string
    connectionRetryWait*: string
    connectionInstructions*: string
    connectionApiFormat*: string
    connectionProviderId*: string
    connectionModelChoices*: seq[tuple[id, name: string]]
    connectionNetworkingInference*: string
    connectionReferencePassages*: string
    datasetName*: string
    datasetSource*: string
    datasetLicense*: string
    datasetPurpose*: string
    datasetText*: string
    datasetApiKey*: string
    datasetReviewed*: bool
    datasetReplaces*: string
    datasetScript*: string
    datasetTransformPreview*: TransformPreview
    datasetTransformPreviewed*: bool
    datasetTransformEpoch*: int
    datasetTransformOpen*: bool
    datasetCrawlOpen*: bool
    datasetCrawlUrl*: string
    datasetCrawlNewSite*: string
    # The account's own Jira, Proxmox and Tailscale link drafts (Model Store > IT assets);
    # secrets are typed here only and cleared once saved.
    jiraLinkBaseUrl*, jiraLinkEmail*, jiraLinkApiToken*: string
    proxmoxLinkUrl*, proxmoxLinkTokenId*, proxmoxLinkSecret*, proxmoxLinkServerName*, proxmoxLinkCa*: string
    proxmoxLinkVerifyTls*: bool
    tailscaleLinkClientId*, tailscaleLinkSecret*: string
    activeView*: AppView
    inspectorTab*: InspectorTab
    composerPanel*: ComposerPanel
    inspectorOpen*: bool
    headerMenuOpen*: bool
    composerDraft*: string
    workflowPanelOpen*: bool
    workflowCapabilityDraft*, workflowAfterDraft*, workflowError*: string
    workflowArgumentDrafts*: JsonNode
    workflowSteps*: seq[WorkflowStep]
    searchDraft*: string
    composerSelectedToolId*: string
    selectedToolId*: string
    selectedPluginId*: string
    pendingDeleteChatId*: string
    chatFilter*, chatRenameId*, chatRenameDraft*: string
    chatActionId*, chatActionError*: string
    chatsRefreshing*, chatsNeedRefresh*: bool
    chatMetadataEpoch*: int
    ## The sidebar's history paging (owner decision, 26 November): where the next page starts (empty when
    ## every chat is loaded), the filter the loaded pages belong to, and whether a page is on its way.
    chatsNextCursor*, chatsPageQuery*: string
    chatsPageLoading*, chatsPageFailed*: bool
    toastMessage*: string
    messages*: seq[ChatMessage]
    run*: RunState
    runEvents*: seq[RunEvent]
    system*: SystemState
    tools*: seq[ToolItem]
    plugins*: seq[PluginItem]
    auth*: AuthState
    chats*: seq[ChatItem]
    currentChatId*: string
    jobObservationEpoch*: int
    chatNavigationEpoch*: int
    authRequestEpoch*: int
    sessions*: seq[AuthSessionItem]
    sessionsLoaded*: bool
    sessionsBusy*, sessionActionBusy*, sessionsNeedRefresh*: bool
    sessionsError*, sessionsNotice*: string
    sessionsEpoch*: int
    preferencesLoaded*, preferencesBusy*, preferencesSaving*: bool
    completionMail*, completionMailDraft*: bool
    preferencesError*, preferencesNotice*: string
    preferencesEpoch*: int
    # Appearance as saved on the server; shown before sign-in as the default.
    themeMode*: ThemeMode
    accent*: Accent
    # Dashboards pinned to the rail, as saved; the "+" list offers every dashboard.
    pinnedViews*: seq[Dashboard]
    pinsKnown*: bool
    ## Whether the agents' gladiators are shown, as saved; shown by default.
    gladiators*: bool
    ## Whether the sidebar is collapsed to its icon rail, as saved; open by default.
    sidebarCollapsed*: bool
    dashboardsOpen*: bool
    pinError*: string
    nextMessageId*: int
    nextEventId*: int
