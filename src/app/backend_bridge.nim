include karax/prelude
import request_context

import std/[asyncjs, json, strutils]

import ../api/client
import ../api/chat_history
import ../api/job_socket
import ../api/job_submission
import ../api/submission_intents
import ../api/extensions
import workflow_request
import ../config/runtime_config

import types
import state
import job_decision
import ludus
import extension_bridge
import chat_bridge
import answer_references
import skills
import server_links


proc applyJobState(
  state: AppState,
  job: JobResponse
) =

  state.run.active = true
  state.run.jobId = job.jobId
  state.run.status = job.status
  state.run.agent = job.selectedAgent
  state.run.tool = job.proposedTool
  # A new or re-read proposal starts with nothing typed for it.
  if state.run.proposal.approvalId != job.proposal.approvalId:
    state.run.confirmTyped = ""
  state.run.proposal = job.proposal
  state.run.decisionError = ""
  state.run.presentations = job.presentations
  state.run.workflowContract = job.workflowContract
  state.run.workflowContractHash = job.workflowContractHash


proc jobFailureMessage(
  job: JobResponse
): string =

  if job.error.len > 0:
    return job.error

  return "The backend job could not be completed."


proc finishCompletedJob(
  state: AppState,
  job: JobResponse,
  restoreHistory: bool = false
) =

  if job.providerAuthPrompt.len > 0:
    state.providerAuthPrompt = job.providerAuthPrompt

  let answer =
    if job.answer.len > 0:
      job.answer
    else:
      "Job completed successfully."

  let references = parseAnswerReferences(job.references)
  let skills = parseAnswerSkills(job.skills)
  if restoreHistory:
    restoreAssistantJobMessage(state, job.jobId, answer, job.presentations, references, skills, handoverCredentialId = job.handoverCredentialId)
  else:
    addAssistantMessage(state, answer, job.presentations, job.jobId, references, skills, handoverCredentialId = job.handoverCredentialId)

  if job.presentations.len > 0:
    addRunEvent(
      state,
      "result",
      "Received structured result data from the completed job."
    )

  addRunEvent(
    state,
    "completion",
    "Phoenix reported the durable job completed."
  )

  showToast(
    state,
    "Completed."
  )


proc finishFailedJob(
  state: AppState,
  job: JobResponse,
  restoreHistory: bool = false
) =

  if job.providerAuthPrompt.len > 0:
    state.providerAuthPrompt = job.providerAuthPrompt

  let failureMessage =
    jobFailureMessage(
      job
    )

  if restoreHistory:
    restoreAssistantJobMessage(state, job.jobId, failureMessage, job.presentations, handoverCredentialId = job.handoverCredentialId)
  else:
    addAssistantMessage(state, failureMessage, job.presentations, job.jobId, handoverCredentialId = job.handoverCredentialId)

  addRunEvent(
    state,
    "failure",
    "Phoenix reported the durable job failed."
  )

  showToast(
    state,
    "Request could not be completed."
  )


proc finishCancelledJob(state: AppState, job: JobResponse, restoreHistory: bool = false) =
  let message =
    if job.error.len > 0: job.error
    else: "The request was cancelled."
  if restoreHistory:
    restoreAssistantJobMessage(state, job.jobId, message, job.presentations, handoverCredentialId = job.handoverCredentialId)
  else:
    addAssistantMessage(state, message, job.presentations, job.jobId, handoverCredentialId = job.handoverCredentialId)
  addRunEvent(state, "cancelled", "Phoenix recorded that you stopped this request.")
  showToast(state, "Request stopped.")


proc finishDeniedJob(state: AppState, job: JobResponse, restoreHistory: bool = false) =
  let message =
    if job.error.len > 0: job.error
    elif job.answer.len > 0: job.answer
    else: "The requested action did not proceed."
  if restoreHistory:
    restoreAssistantJobMessage(state, job.jobId, message, job.presentations, handoverCredentialId = job.handoverCredentialId)
  else:
    addAssistantMessage(state, message, job.presentations, job.jobId, handoverCredentialId = job.handoverCredentialId)
  addRunEvent(state, "denied", "Phoenix reported that the action did not proceed. The saved response contains the reason.")
  showToast(state, "Action did not proceed.")


proc finishReconciliationRequired(
  state: AppState,
  job: JobResponse,
  restoreHistory: bool = false
) =

  let message =
    if job.error.len > 0:
      job.error
    else:
      "The approved action has an unresolved execution outcome. Automatic retry is disabled; trusted reconciliation is required."

  if restoreHistory:
    restoreAssistantJobMessage(state, job.jobId, message, job.presentations, handoverCredentialId = job.handoverCredentialId)
  else:
    addAssistantMessage(state, message, job.presentations, job.jobId, handoverCredentialId = job.handoverCredentialId)

  addRunEvent(
    state,
    "reconciliation",
    "Phoenix reported an unresolved approval outcome. Automatic retry is disabled."
  )

  showToast(
    state,
    "Reconciliation required."
  )


proc finishWaitingApproval(
  state: AppState,
  job: JobResponse,
  addMessage: bool,
  restoreHistory: bool = false
) =

  if addMessage or restoreHistory:
    let approvalMessage =
      if job.answer.len > 0:
        job.answer
      else:
        "This action requires your approval before it can continue."

    if restoreHistory:
      restoreAssistantJobMessage(state, job.jobId, approvalMessage, job.presentations, handoverCredentialId = job.handoverCredentialId)
    else:
      addAssistantMessage(state, approvalMessage, job.presentations, job.jobId, handoverCredentialId = job.handoverCredentialId)

  addRunEvent(
    state,
    "approval",
    "Phoenix reported that explicit approval is required."
  )

  showToast(
    state,
    "Waiting for your approval."
  )


proc pollBackendJob*(
  state: AppState,
  jobId: string,
  addWaitingMessage: bool = true,
  restoreHistory: bool = false
) {.async.} =

  if jobId.len == 0:
    return

  let sessionId = state.auth.sessionId
  let chatId = state.currentChatId
  inc state.jobObservationEpoch
  let observationEpoch = state.jobObservationEpoch
  var waitingPresented = false

  proc isCurrent(): bool =
    state.auth.authenticated and state.auth.sessionId == sessionId and
      state.currentChatId == chatId and state.run.jobId == jobId and
      state.jobObservationEpoch == observationEpoch

  proc updateMode(mode: cstring) =
    if isCurrent():
      state.run.observationMode = $mode
      redraw(kxi)

  proc updateProgress(stage: cstring, agent: cstring) =
    if isCurrent() and state.run.status in ["pending", "processing"]:
      state.run.progressStage = $stage
      # nil when the AI named no agent for this step
      state.run.progressAgent = if agent.isNil: "" else: $agent
      noteAgentStep(state.run)
      redraw(kxi)

  # Streamed answer text is a preview of the current attempt only; the
  # saved result read below replaces it (FR-080).
  proc updateAnswer(sequence: int, part: cstring) =
    if isCurrent() and state.run.status in ["pending", "processing"]:
      state.run.answerPreview.add($part)
      redraw(kxi)

  let observer = observeJob(cstring(frontendConfig.backendBaseUrl), cstring(jobId),
    cstring(state.auth.csrfToken), frontendConfig.pollIntervalMs,
    isCurrent, updateMode, updateProgress, updateAnswer)

  # A durable job outlives one failed read (a brief backend or storage
  # outage). Retry at the observer's pace; give up only after repeated
  # failures so a real outage still surfaces.
  const maxReadFailures = 6
  var readFailures = 0

  try:
    while true:
      if not isCurrent():
        return

      let previousStatus =
        state.run.status
      let previousApprovalId = state.run.proposal.approvalId

      var job: JobResponse
      try:
        job = await getJob(jobId)
        readFailures = 0
      except CatchableError:
        inc readFailures
        if readFailures >= maxReadFailures:
          raise
        if not isCurrent():
          return
        addRunEvent(state, "connection",
          "Reading the job failed; retrying (" & $readFailures & "/" & $maxReadFailures & ").")
        await observer.waitForUpdate()
        continue

      # A delayed response belongs to its original account, chat and job.
      if not isCurrent():
        return

      applyJobState(
        state,
        job
      )
      # The outcome (approval asked, finished, failed) is the job agent's last step.
      noteAgentStep(state.run)

      if job.status != previousStatus:
        state.run.progressStage = ""
        state.run.progressAgent = ""
        state.run.answerPreview = ""
        addRunEvent(
          state,
          "status",
          "Durable job state changed: " &
          previousStatus &
          " -> " &
          job.status
        )

      redraw(
        kxi
      )

      case job.status

      of "completed":
        finishCompletedJob(
          state,
          job,
          restoreHistory or waitingPresented
        )
        redraw(kxi)
        return

      of "denied":
        finishDeniedJob(state, job, restoreHistory or waitingPresented)
        redraw(kxi)
        return

      of "cancelled":
        finishCancelledJob(state, job, restoreHistory or waitingPresented)
        redraw(kxi)
        return

      of "failed":
        finishFailedJob(
          state,
          job,
          restoreHistory or waitingPresented
        )
        redraw(kxi)
        return

      of "waiting_approval":
        if not waitingPresented or previousStatus != job.status or previousApprovalId != job.proposal.approvalId:
          finishWaitingApproval(state, job, addWaitingMessage and not waitingPresented,
            restoreHistory = restoreHistory or waitingPresented)
          waitingPresented = true
          redraw(kxi)

      of "reconciliation_required", "outcome_unknown":
        finishReconciliationRequired(
          state,
          job,
          restoreHistory or waitingPresented
        )
        redraw(kxi)
        return

      of "pending", "processing", "approving":
        discard

      else:
        addRunEvent(
          state,
          "status",
          "Phoenix returned a job state this frontend does not yet render."
        )

        showToast(
          state,
          "Job state changed. Refresh the chat to continue."
        )

        redraw(kxi)
        return

      await observer.waitForUpdate()

  except CatchableError:
    if not isCurrent():
      return

    addRunEvent(
      state,
      "connection",
      "Observation was interrupted before the durable job reached a terminal state."
    )

    showToast(
      state,
      "Connection interrupted. Reload or reopen this chat to resume."
    )

    state.run.observationMode = "interrupted"

    redraw(kxi)

  finally:
    observer.closeObservation()
    if isCurrent() and state.run.observationMode != "interrupted":
      state.run.observationMode = ""
    # The sidebar marks chats that are still working; this job's chat may
    # have just finished, or the user may have moved to another chat.
    if state.auth.authenticated and state.auth.sessionId == sessionId:
      discard refreshChatMetadata(state)


proc resumeBackendJob*(
  state: AppState
) {.async.} =

  if not state.run.active or
     state.run.jobId.len == 0:
    return

  if state.run.status notin restorableJobStates:
    return

  # Saved history locates the job; its current GET is the authority for
  # approval controls and execution outcome, including after a reload.
  # Reading durable state is safe after an interrupted approve/reject response:
  # it never resubmits the mutation decision.
  state.run.decisionError = ""
  state.run.status = "restoring"
  redraw(kxi)

  addRunEvent(
    state,
    "resume",
    "Resuming observation of the durable backend job."
  )

  await pollBackendJob(
    state,
    state.run.jobId,
    false,
    restoreHistory = true
  )


proc clearComposerInput(sent: cstring) {.importjs: """
((sent) => { const input = globalThis.document?.getElementById('messageInput'); if (input && input.value === sent) input.value = ''; })(#)
""".}
  ## Karax refreshes a textarea's live value only when its rendered value
  ## changes; text typed and sent within one frame never rendered, so the
  ## field the server-reserved request consumed is cleared directly.

proc submitBackendJob*(
  state: AppState,
  message: string,
  recovering: bool = false,
  credentialOnce: JsonNode = nil
) {.async.} =

  if not state.auth.authenticated:
    showToast(
      state,
      "Sign in before submitting a request."
    )
    return

  # History/create-chat navigation retains the old chat until its response
  # arrives. New work must wait rather than target that previous chat.
  # Recovery is different: history has already applied its authoritative
  # chat and is replaying a pinned submission identity, not starting work.
  if state.auth.loading and not recovering:
    showToast(state, "Wait for your workspace to finish loading before sending.")
    return

  if state.currentChatId.len == 0:
    showToast(
      state,
      "Create or select a chat before submitting a request."
    )
    return

  let submissionOwner = state.auth.userId
  let submissionChat = state.currentChatId
  let reservationContext = navigationContext(state)
  let submittedDraft = state.composerDraft
  var submission: PendingSubmission
  try:
    if recovering:
      submission = serverPendingSubmission(submissionOwner, submissionChat)
      if submission.identity.len == 0 or submission.message != message:
        raise newException(ValueError, "The saved request no longer matches this recovery.")
    else:
      submission = await reserveServerSubmission(submissionOwner, submissionChat, message,
        state.auth.csrfToken, workflowContract(state.workflowSteps))
      if not matchesNavigation(state, reservationContext) or state.currentChatId != submissionChat: return
      if credentialOnce != nil:
        var lease = credentialOnce.copy
        lease["submission_id"] = %submission.identity
        discard await extensionRequest("credential_once", lease, state.auth.csrfToken)
        # The saved lease is encrypted and scoped to this newly reserved request.
        # Remove the typed value from browser state before the job is submitted.
        state.jiraLinkApiToken = ""
        state.proxmoxLinkSecret = ""
        state.proxmoxLinkCa = ""
        state.tailscaleLinkSecret = ""
        state.providerAuthPrompt = ""
  except CatchableError as exc:
    if credentialOnce != nil:
      state.extensionError = exc.msg
    showToast(state, "No new request was sent. " & exc.msg)
    redraw(kxi)
    return

  # Consume only the composer text this request actually prepared. A local
  # storage/validation failure leaves it editable; recovery and later replies
  # must not erase an independently typed next message.
  if not recovering and submittedDraft.strip() == message and
      state.composerDraft == submittedDraft:
    setComposerDraft(state, "")
    clearComposerInput(cstring(submittedDraft))

  if not recovering or state.messages.len == 0 or
      state.messages[^1].role != mrUser or state.messages[^1].content != message:
    addUserMessage(state, message)

  state.run =
    RunState(
      active: true,
      request: message,
      jobId: "",
      status: "submitting",
      agent: "",
      tool: "",
      workflowContract: submission.workflowContract,
      presentations: @[]
    )

  state.runEvents.setLen(0)
  state.inspectorTab = tabRun
  inc state.jobObservationEpoch
  let submissionEpoch = state.jobObservationEpoch
  let submissionSession = state.auth.sessionId

  proc submissionIsCurrent(): bool =
    state.auth.authenticated and state.auth.sessionId == submissionSession and
      state.currentChatId == submissionChat and state.jobObservationEpoch == submissionEpoch

  addRunEvent(
    state,
    "request",
    "Submitting request to the durable Phoenix job API."
  )

  showToast(
    state,
    "Submitting request…"
  )

  redraw(kxi)

  try:
    let response =
      await createJob(
        chatId = submissionChat,
        message = message,
        csrfToken = state.auth.csrfToken,
        submissionId = submission.identity,
        workflowContract = submission.workflowContract
      )

    if not submissionIsCurrent():
      return

    if response.submissionId != submission.identity:
      raise newException(ValueError, "The response did not confirm the reserved request identity.")
    await confirmServerSubmission(submissionOwner, submissionChat, submission.identity, state.auth.csrfToken)
    if not submissionIsCurrent(): return
    clearWorkflowDraft(state)
    state.run.workflowContractHash = response.workflowContractHash

    state.run.jobId = response.jobId
    state.run.status = response.status
    # The saved request may have named this chat, and its job now marks the
    # chat as working in the sidebar.
    discard refreshChatMetadata(state)

    addRunEvent(
      state,
      "backend",
      "Phoenix accepted the durable job."
    )

    showToast(
      state,
      (if response.status == "pending": "Queued." else: "Saved submission recovered. Checking its current result.")
    )

    redraw(kxi)

    await pollBackendJob(
      state,
      response.jobId,
      true,
      restoreHistory = recovering
    )

  except JobCreateRejectedError as exc:
    if not submissionIsCurrent(): return
    # Phoenix releases the request only when it refused it before admission.
    # Its saved slot is the authority; anything else stays recoverable.
    var released = false
    try:
      released = (await readIntent(submissionOwner, "chat", submissionChat)).state == "rejected"
    except CatchableError:
      discard
    if not submissionIsCurrent(): return
    if released:
      state.run.status = "failed"
      addRunEvent(state, "submission", "Phoenix rejected this submission before acknowledging a job.")
      addAssistantMessage(state, "The request was rejected. " & exc.msg)
      showToast(state, "Request rejected. Check the saved response.")
    else:
      state.run.status = "submission_unknown"
      addRunEvent(state, "submission", "Phoenix refused this attempt; the saved request is still unconfirmed.")
      addAssistantMessage(state, "This attempt was refused (" & exc.msg & "). The saved request is kept: use Check saved submission to retry it unchanged.")
      showToast(state, "Attempt refused. Check the saved submission.")
    redraw(kxi)

  except CatchableError:
    if not submissionIsCurrent():
      return
    if state.run.jobId.len == 0:
      state.run.status = "submission_unknown"

    addRunEvent(
      state,
      "connection",
      "The submission acknowledgement was interrupted. Its durable outcome has not been confirmed."
    )

    addAssistantMessage(
      state,
      "The submission outcome is not yet confirmed. Use Check saved submission or reopen this chat to recover the same request. Do not submit a new copy."
    )

    showToast(
      state,
      "Submission not confirmed. Check the saved submission."
    )

    redraw(kxi)


proc submitProviderCredentialOnce*(state: AppState) {.async.} =
  ## An explicit user action resubmits the exact previous request with a
  ## short-lived credential lease, never placing the secret in chat text.
  let provider = state.providerAuthPrompt
  if provider notin ["jira", "proxmox", "tailscale"] or not state.auth.authenticated:
    return
  if state.run.request.len == 0 or state.currentChatId.len == 0:
    state.extensionError = "The original request is no longer available. Reopen it and try again."
    redraw(kxi)
    return
  if state.run.status in ["submitting", "submission_unknown", "restoring", "pending", "processing",
                          "waiting_approval", "approving", "rejecting"]:
    state.extensionError = "Wait for the current request to finish before trying credentials."
    redraw(kxi)
    return

  var input: JsonNode
  if provider == "jira":
    if not jiraLinkReady(state.jiraLinkBaseUrl, state.jiraLinkEmail, state.jiraLinkApiToken, false):
      state.extensionError = "Enter the Jira HTTPS address, account email and API token."
      redraw(kxi)
      return
    let link = jiraLinkPayload(state.jiraLinkBaseUrl, state.jiraLinkEmail, state.jiraLinkApiToken)
    input = %*{"kind": "jira", "credential": link["link"]}
  elif provider == "proxmox":
    if not proxmoxLinkReady(state.proxmoxLinkUrl, state.proxmoxLinkTokenId, state.proxmoxLinkSecret, false):
      state.extensionError = "Enter the Proxmox HTTPS address, API token ID and token secret."
      redraw(kxi)
      return
    let link = proxmoxLinkPayload(state.proxmoxLinkUrl, state.proxmoxLinkTokenId,
      state.proxmoxLinkSecret, state.proxmoxLinkVerifyTls, state.proxmoxLinkServerName, state.proxmoxLinkCa)
    input = %*{"kind": "proxmox", "credential": link["link"]}
  else:
    if not tailscaleLinkReady(state.tailscaleLinkClientId, state.tailscaleLinkSecret, false):
      state.extensionError = "Enter the Tailscale OAuth client ID and client secret."
      redraw(kxi)
      return
    let link = tailscaleLinkPayload(state.tailscaleLinkClientId, state.tailscaleLinkSecret)
    input = %*{"kind": "tailscale", "credential": link["link"]}

  state.extensionBusy = true
  state.extensionError = ""
  redraw(kxi)
  try:
    await submitBackendJob(state, state.run.request, credentialOnce = input)
  finally:
    state.jiraLinkApiToken = ""
    state.proxmoxLinkSecret = ""
    state.proxmoxLinkCa = ""
    state.tailscaleLinkSecret = ""
    state.extensionBusy = false
    redraw(kxi)


proc recoverPendingSubmission*(state: AppState): bool =
  if not state.auth.authenticated or state.currentChatId.len == 0: return false
  try:
    let submission = serverPendingSubmission(state.auth.userId, state.currentChatId)
    if submission.identity.len == 0: return false
    discard submitBackendJob(state, submission.message, recovering = true)
    return true
  except CatchableError as exc:
    state.run = RunState(active: true, status: "submission_unknown")
    showToast(state, "The saved submission cannot be checked. " & exc.msg)
    redraw(kxi)
    return true


proc decidePendingJob(state: AppState, decision: JobDecision) {.async.} =
  if not canDecideJob(state) or decision == jdApprove and not canApproveJob(state, state.run.confirmTyped):
    showToast(state, "A saved action with reviewable details must be waiting for your decision.")
    redraw(kxi)
    return

  let context = captureDecisionContext(state)
  # An in-flight observation must not restore waiting_approval over a decision
  # being submitted. Only its response or a new authorized GET may resolve it.
  inc state.jobObservationEpoch
  state.run.observationMode = ""
  state.run.progressStage = ""
  state.run.progressAgent = ""
  state.run.answerPreview = ""
  let eventKind = if decision == jdApprove: "approval" else: "rejection"
  state.run.status = decisionStatus(decision)
  state.run.decisionError = ""
  addRunEvent(state, eventKind, "Submitting your explicit action decision to Phoenix.")
  redraw(kxi)

  try:
    let confirmName = if decision == jdApprove: state.run.confirmTyped else: ""
    let job = await decideJob(context.jobId, state.auth.csrfToken, decision, context.approvalId, confirmName)
    if not matchesDecisionContext(state, context):
      return
    if job.jobId != context.jobId:
      raise newException(ValueError, "Decision response belongs to another job.")

    applyJobState(state, job)
    case job.status
    of "completed": finishCompletedJob(state, job, restoreHistory = true)
    of "denied": finishDeniedJob(state, job, restoreHistory = true)
    of "failed": finishFailedJob(state, job, restoreHistory = true)
    of "waiting_approval":
      await pollBackendJob(state, context.jobId, false, restoreHistory = true)
    of "reconciliation_required", "outcome_unknown": finishReconciliationRequired(state, job, restoreHistory = true)
    of "pending", "processing", "approving":
      addRunEvent(state, eventKind, "The backend accepted the decision; observing its durable result.")
      redraw(kxi)
      await pollBackendJob(state, context.jobId, false, restoreHistory = true)
    else:
      showToast(state, "The saved decision state changed. Reload this chat to check its result.")
  except CatchableError:
    if not matchesDecisionContext(state, context):
      return
    # No local cancellation or retry: an interrupted response cannot reveal
    # whether either decision reached the server. A later GET is authoritative.
    state.run.status = decisionStatus(decision)
    state.run.decisionError = "The decision response was interrupted. Reload this chat to check the saved outcome before trying again."
    addRunEvent(state, "connection", state.run.decisionError)
    showToast(state, state.run.decisionError)
  redraw(kxi)


proc approvePendingJob*(state: AppState) {.async.} =
  await decidePendingJob(state, jdApprove)


proc rejectPendingJob*(state: AppState) {.async.} =
  await decidePendingJob(state, jdReject)


proc cancelRunningJob*(state: AppState) {.async.} =
  ## Stops the current chat's queued or running request. Phoenix records the
  ## cancel; the running observation then sees the saved state and ends.
  if not canCancelJob(state):
    return
  let jobId = state.run.jobId
  # The running observation must not also finish this job; the cancel
  # response, or a later authorized read, settles it once.
  inc state.jobObservationEpoch
  state.run.observationMode = ""
  state.run.progressStage = ""
  state.run.progressAgent = ""
  state.run.answerPreview = ""
  addRunEvent(state, "cancel", "Asking Phoenix to stop this request.")
  redraw(kxi)
  try:
    let job = await cancelJob(jobId, state.auth.csrfToken)
    if state.run.jobId != jobId:
      return
    applyJobState(state, job)
    if job.status == "cancelled":
      finishCancelledJob(state, job, restoreHistory = true)
    else:
      # It finished or moved on first; observe its saved state.
      await pollBackendJob(state, jobId, false, restoreHistory = true)
  except CatchableError as error:
    if state.run.jobId != jobId:
      return
    # Nothing was cancelled, or the reply was lost: resume observing the job.
    discard pollBackendJob(state, jobId, false, restoreHistory = true)
    if "job_waiting_approval" in error.msg:
      showToast(state, "This request is waiting for your approval. Approve or reject it instead.")
    elif "job_already_finished" in error.msg:
      showToast(state, "This request had already finished.")
    else:
      showToast(state, "The request could not be stopped. Check its status before trying again.")
  redraw(kxi)




proc refreshIntegrationStatus(
  state: AppState
) {.async.} =
  let session = state.auth.sessionId
  try:
    let integrations =
      await getIntegrationStatus()

    if not state.auth.authenticated or state.auth.sessionId != session: return

    state.system.integrationsError =
      ""

    state.plugins.setLen(0)
    for item in integrations.items:
      state.plugins.add(PluginItem(id: item["id"].getStr,
        name: (if item.hasKey("name"): item["name"].getStr else: item["id"].getStr),
        connected: item.hasKey("configured") and item["configured"].getBool))

  except CatchableError as exc:
    if state.auth.authenticated and state.auth.sessionId == session:
      state.system.integrationsError = exc.msg

proc refreshSystemStatusBase(
  state: AppState
) {.async.} =

  if state.system.checking:
    return

  state.system.checking = true
  state.system.error = ""

  redraw(kxi)

  try:
    let health =
      await getSystemHealth()

    state.system.checked = true
    state.system.backendConnected = health.backendConnected
    state.system.databaseDown = health.databaseDown
    state.system.aiReachable = health.aiReachable
    state.system.aiHealthy = health.aiHealthy
    state.system.aiReady = health.aiReady

  except CatchableError:
    state.system.checked = true
    state.system.backendConnected = false
    state.system.databaseDown = false
    state.system.aiReachable = false
    state.system.aiHealthy = false
    state.system.aiReady = false
    state.system.error = "System status is currently unavailable."

  finally:
    state.system.checking = false

  redraw(kxi)


## Public service health only, for the status bar's periodic re-read: the
## integrations and capability catalog are refreshed on explicit request.
proc refreshServiceHealth*(state: AppState) {.async.} =
  await refreshSystemStatusBase(state)


proc refreshSystemStatus*(
  state: AppState
) {.async.} =
  await refreshSystemStatusBase(
    state
  )

  await refreshIntegrationStatus(
    state
  )

  await refreshExtensions(state)

  redraw(
    kxi
  )
