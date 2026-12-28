import types
import proxmox_snapshot
import tailnet_snapshot
import proxmox_health
import operations_snapshot
import run_graph
import feedback_review
import learning
import workflows
import automation_board
import auto_work
import engineering

type
  AccountRequestContext* = object
    userId*, sessionId*: string
  ChatNavigationContext* = object
    account*: AccountRequestContext
    epoch*: int
  OperationsRequestContext* = object
    account*: AccountRequestContext
    epoch*: int

proc accountContext*(state: AppState): AccountRequestContext =
  AccountRequestContext(userId: state.auth.userId, sessionId: state.auth.sessionId)

proc matchesAccount*(state: AppState, context: AccountRequestContext): bool =
  state.auth.authenticated and context.userId.len > 0 and context.sessionId.len > 0 and
    state.auth.userId == context.userId and state.auth.sessionId == context.sessionId

proc navigationContext*(state: AppState): ChatNavigationContext =
  ChatNavigationContext(account: accountContext(state), epoch: state.chatNavigationEpoch)

proc beginNavigation*(state: AppState): ChatNavigationContext =
  inc state.chatNavigationEpoch
  navigationContext(state)

proc matchesNavigation*(state: AppState, context: ChatNavigationContext): bool =
  matchesAccount(state, context.account) and state.chatNavigationEpoch == context.epoch

proc beginAuthRequest*(state: AppState): int =
  inc state.authRequestEpoch
  state.authRequestEpoch

proc matchesAuthRequest*(state: AppState, epoch: int): bool =
  state.authRequestEpoch == epoch

proc beginOperationsRequest*(state: AppState): OperationsRequestContext =
  inc state.operationsEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.operationsEpoch)

proc matchesOperationsRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.operationsEpoch == request.epoch

proc beginProxmoxRequest*(state: AppState): OperationsRequestContext =
  inc state.proxmoxEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.proxmoxEpoch)

proc matchesProxmoxRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.proxmoxEpoch == request.epoch

proc beginProxmoxActionRequest*(state: AppState): OperationsRequestContext =
  ## Action proposals and decisions; overview refreshes never invalidate them.
  inc state.proxmoxActionEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.proxmoxActionEpoch)

proc matchesProxmoxActionRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.proxmoxActionEpoch == request.epoch

proc proxmoxActionsAccount*(state: AppState): OperationsRequestContext =
  ## The current owner, without starting a new action request.
  OperationsRequestContext(account: accountContext(state), epoch: state.proxmoxActionEpoch)

proc beginTailnetRequest*(state: AppState): OperationsRequestContext =
  inc state.tailnetEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.tailnetEpoch)

proc matchesTailnetRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.tailnetEpoch == request.epoch

proc beginProxmoxHealthRequest*(state: AppState): OperationsRequestContext =
  inc state.proxmoxHealthEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.proxmoxHealthEpoch)

proc matchesProxmoxHealthRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.proxmoxHealthEpoch == request.epoch

proc clearOperations*(state: AppState) =
  inc state.operationsEpoch
  state.operations = OperationsSnapshot()
  state.operationsLoaded = false
  state.operationsBusy = false
  state.operationsError = ""
  state.operationsExpandedJob = ""
  # Recorded runs belong to the account that made them.
  inc state.runGraphEpoch
  state.runGraphPage = RunGraphPage()
  state.runGraphJob = ""
  state.runGraph = RunGraphRead()
  state.runGraphError = ""
  state.runGraphBusy = false
  inc state.proxmoxEpoch
  state.proxmox = ProxmoxSnapshot()
  state.proxmoxLoaded = false
  state.proxmoxBusy = false
  state.proxmoxError = ""
  state.proxmoxErrorMessage = ""
  state.proxmoxErrorReason = ""
  # A confirmation belongs to the owner who opened it.
  inc state.proxmoxActionEpoch
  state.proxmoxActions = @[]
  state.proxmoxActionBusy = false
  state.proxmoxActionError = ""
  state.proxmoxActionsError = ""
  state.proxmoxConfirming = ""
  state.proxmoxChangeGuest = 0
  state.proxmoxChangeNode = ""
  state.proxmoxChangeAction = ""
  state.proxmoxNewGuestNode = ""
  state.proxmoxNewVmNode = ""
  state.proxmoxConfirmName = ""
  inc state.tailnetEpoch
  state.tailnet = TailnetSnapshot()
  state.tailnetLoaded = false
  state.tailnetBusy = false
  state.tailnetError = ""
  state.tailnetErrorReason = ""
  state.tailnetErrorMessage = ""
  inc state.proxmoxHealthEpoch
  state.proxmoxHealth = ProxmoxHealth()
  state.proxmoxHealthLoaded = false
  state.proxmoxHealthBusy = false
  state.proxmoxHealthError = ""
  state.proxmoxHealthErrorReason = ""
  state.proxmoxHealthErrorMessage = ""
  # The review queue belongs to the signed-in reviewer as well.
  inc state.reviewEpoch
  state.reviewItems = @[]
  state.reviewLoaded = false
  state.reviewBusy = false
  state.reviewShowDecided = false
  state.reviewError = ""
  state.reviewDeciding = ""
  state.reviewItemErrors = @[]
  state.reviewReasons = @[]
  # Knowledge searches and hits belong to the signed-in owner.
  inc state.knowledgeEpoch
  state.knowledgeHits = @[]
  state.knowledgeSearched = false
  state.knowledgeBusy = false
  state.knowledgeError = ""
  state.knowledgeQuery = ""
  state.knowledgeSource = ""
  # Reopened answer passages are the signed-in owner's reference text.
  inc state.referenceEpoch
  state.referencePassages = @[]
  state.referenceOpening = ""
  state.referenceError = ""
  state.referenceErrorLocator = ""
  inc state.learningEpoch
  state.learningCatalog = LearningCatalog()
  state.learningPreflight = LearningPreflight()
  state.learningLoaded = false
  state.learningBusy = false
  state.learningChecking = false
  state.learningError = ""
  state.learningMethod = ""
  state.learningRole = ""
  state.learningTuning = ""
  state.learningModel = ""
  state.learningDataset = ""
  state.learningCheckedRequest = nil
  inc state.learningRunsEpoch
  inc state.learningMutationEpoch
  state.learningRuns = @[]
  state.learningRunsLoaded = false
  state.learningStarting = false
  state.learningCancelling = ""
  state.learningRunError = ""
  state.learningRunsError = ""
  state.learningRecoveryError = ""
  state.learningReconciling = false
  state.learningRecoveryChecked = false
  state.learningPendingRequest = nil
  inc state.learningCorrectionsEpoch
  state.learningCorrections = LearningCorrections()
  state.learningCorrectionsLoaded = false
  state.learningCorrectionsSaving = false
  state.learningCorrectionsError = ""
  # Saved workflows, the open canvas and its run identity belong to the owner.
  inc state.automationEpoch
  state.automationWorkflows = @[]
  state.automationDraft = WorkflowDraft(name: "New workflow")
  state.automationPendingRun = WorkflowPendingRun()
  state.automationRuns = @[]
  state.automationLoaded = false
  state.automationBusy = false
  state.automationSaving = false
  state.automationRunning = false
  state.automationDirty = false
  state.automationError = ""
  state.automationNotice = ""
  state.automationSelectedNode = ""
  state.automationRunMessage = ""
  state.automationRecoveryError = ""
  state.automationRunConfirmed = false
  state.automationAddCapability = ""
  state.automationAddAfter = ""
  # The automation board belongs to the machine owner: nothing of it survives an account change.
  inc state.automationBoardEpoch
  state.automationBoard = AutomationBoard()
  state.automationBoardBusy = false
  state.automationBoardSending = false
  state.automationBoardError = ""
  state.automationBoardNotice = ""
  state.automationPauseReason = ""
  state.automationBoardOwnerOnly = false
  # Ticket auto-work belongs to the machine owner: nothing of it survives an account change.
  inc state.autoWorkEpoch
  state.autoWork = AutoWorkPanel()
  state.autoWorkLoading = false
  state.autoWorkSending = false
  state.autoWorkOwnerOnly = false
  state.autoWorkErrorText = ""
  state.autoWorkNotice = ""
  state.autoWorkKey = ""
  # Topologies, drift reports and netlist reports belong to the signed-in owner.
  inc state.engineeringEpoch
  state.engineeringTopologies = @[]
  state.engineeringDraft = TopologyDraft(name: "New topology")
  state.engineeringDrift = DriftReport()
  state.engineeringNetlist = NetlistReport()
  state.engineeringHasDrift = false
  state.engineeringHasNetlist = false
  state.engineeringLoaded = false
  state.engineeringBusy = false
  state.engineeringSaving = false
  state.engineeringChecking = false
  state.engineeringDirty = false
  state.engineeringError = ""
  state.engineeringNotice = ""
  state.engineeringSelectedNode = ""
  state.engineeringEdgeTarget = ""
  state.engineeringNetlistText = ""
  state.engineeringNetlistName = ""
  # Account settings and session inventories are owned by this exact session.
  inc state.sessionsEpoch
  state.sessions = @[]
  state.sessionsLoaded = false
  state.sessionsBusy = false
  state.sessionActionBusy = false
  state.sessionsNeedRefresh = false
  state.sessionsError = ""
  state.sessionsNotice = ""
  inc state.preferencesEpoch
  state.preferencesLoaded = false
  state.preferencesBusy = false
  state.preferencesSaving = false
  state.completionMail = false
  state.completionMailDraft = false
  state.preferencesError = ""
  state.preferencesNotice = ""
  # The next owner starts from the default appearance until their own loads.
  state.themeMode = themeDark
  state.accent = accentMono
  # Pins belong to the owner: none are shown until this owner's own load.
  state.pinnedViews = @[]
  state.pinsKnown = false
  state.gladiators = true
  state.sidebarCollapsed = false
  state.settingsSection = settingsProfile
  state.dashboardsOpen = false
  state.pinError = ""

proc beginReviewRequest*(state: AppState): OperationsRequestContext =
  inc state.reviewEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.reviewEpoch)

proc matchesReviewRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.reviewEpoch == request.epoch

proc beginKnowledgeRequest*(state: AppState): OperationsRequestContext =
  inc state.knowledgeEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.knowledgeEpoch)

proc matchesKnowledgeRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.knowledgeEpoch == request.epoch

proc beginReferenceRequest*(state: AppState): OperationsRequestContext =
  inc state.referenceEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.referenceEpoch)

proc matchesReferenceRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.referenceEpoch == request.epoch

proc beginLearningRunsRequest*(state: AppState): OperationsRequestContext =
  inc state.learningRunsEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.learningRunsEpoch)

proc matchesLearningRunsRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.learningRunsEpoch == request.epoch

proc beginLearningMutationRequest*(state: AppState): OperationsRequestContext =
  inc state.learningMutationEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.learningMutationEpoch)

proc matchesLearningMutationRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.learningMutationEpoch == request.epoch

proc beginLearningCorrectionsRequest*(state: AppState): OperationsRequestContext =
  inc state.learningCorrectionsEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.learningCorrectionsEpoch)

proc matchesLearningCorrectionsRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.learningCorrectionsEpoch == request.epoch

proc beginLearningRequest*(state: AppState): OperationsRequestContext =
  inc state.learningEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.learningEpoch)

proc matchesLearningRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.learningEpoch == request.epoch

proc beginWorkflowRequest*(state: AppState): OperationsRequestContext =
  inc state.automationEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.automationEpoch)

proc matchesWorkflowRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.automationEpoch == request.epoch

proc beginAutomationBoardRequest*(state: AppState): OperationsRequestContext =
  inc state.automationBoardEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.automationBoardEpoch)

proc matchesAutomationBoardRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.automationBoardEpoch == request.epoch

proc beginAutoWorkRequest*(state: AppState): OperationsRequestContext =
  inc state.autoWorkEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.autoWorkEpoch)

proc matchesAutoWorkRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.autoWorkEpoch == request.epoch

proc beginEngineeringRequest*(state: AppState): OperationsRequestContext =
  inc state.engineeringEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.engineeringEpoch)

proc matchesEngineeringRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.engineeringEpoch == request.epoch

proc isReviewer*(state: AppState): bool =
  ## The backend enforces this; the UI only hides what would be refused.
  state.auth.authenticated and state.auth.role == "admin"

proc reviewQueueItems*(state: AppState): seq[ReviewItem] = state.reviewItems

proc beginSessionsRequest*(state: AppState): OperationsRequestContext =
  inc state.sessionsEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.sessionsEpoch)

proc matchesSessionsRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.sessionsEpoch == request.epoch

proc beginPreferencesRequest*(state: AppState): OperationsRequestContext =
  inc state.preferencesEpoch
  OperationsRequestContext(account: accountContext(state), epoch: state.preferencesEpoch)

proc matchesPreferencesRequest*(state: AppState, request: OperationsRequestContext): bool =
  matchesAccount(state, request.account) and state.preferencesEpoch == request.epoch
