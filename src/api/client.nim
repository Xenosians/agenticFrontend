import std/[
  asyncjs,
  jsfetch,
  jsheaders,
  json
]

from std/httpcore import
  HttpGet,
  HttpPost

import ../app/types
import ../app/job_decision
import ../app/job_feedback
import ../app/credential_handover
import tool_proposal
import approval_result
import http_call
import ../config/runtime_config


type
  JobCreateRejectedError* = object of ValueError

  JobCreateResponse* = object
    jobId*: string
    status*: string
    submissionId*: string
    workflowContract*: JsonNode
    workflowContractHash*: string


  JobResponse* = object
    jobId*: string
    status*: string
    workflowContract*: JsonNode
    workflowContractHash*: string

    selectedAgent*: string
    proposedTool*: string
    proposal*: ToolProposal

    answer*: string
    error*: string
    ## Citations of the reference passages the answer's model was given.
    references*: JsonNode
    ## The owner's skill versions that guided the answer (identities only).
    skills*: JsonNode
    ## A temporary password the approved action saved for one-time hand-over.
    handoverCredentialId*: string
    ## Only an allow-listed provider with an explicit not_configured receipt can open a typed connection prompt.
    providerAuthPrompt*: string

    presentations*: seq[
      ResultCard
    ]


  SystemHealthResponse* = object
    backendConnected*: bool
    databaseDown*: bool

    aiReachable*: bool
    aiHealthy*: bool
    aiReady*: bool


  IntegrationStatusResponse* = object
    items*: JsonNode
    openwrtConfigured*: bool


proc jsonValueText(
  node: JsonNode,
  key: string
): string =

  if node.kind != JObject:
    return ""

  if not node.hasKey(
    key
  ):
    return ""


  let value =
    node[
      key
    ]


  case value.kind

  of JString:
    return value.getStr()

  of JNull:
    return ""

  else:
    return $value


proc jsonValueBool(
  node: JsonNode,
  key: string
): bool =

  if node.kind != JObject:
    return false

  if not node.hasKey(
    key
  ):
    return false


  let value =
    node[
      key
    ]


  if value.kind ==
     JBool:

    return value.getBool()


  return false


proc publicApiError(
  responseStatus: string,
  responseBody: string
): ref ValueError =

  var
    code =
      "request_failed"

    message =
      "The request could not be completed."


  try:

    let data =
      decodeJson(
        responseBody
      )


    let parsedCode =
      jsonValueText(
        data,
        "error"
      )


    let parsedMessage =
      jsonValueText(
        data,
        "message"
      )


    if parsedCode.len > 0:
      code =
        parsedCode


    if parsedMessage.len > 0:
      message =
        parsedMessage


  except CatchableError:
    discard


  newException(
    ValueError,
    "HTTP " &
    responseStatus &
    " · " &
    code &
    " · " &
    message
  )


proc parseResultField(
  node: JsonNode,
  field: var ResultCardField
): bool =

  if node.kind != JObject:
    return false


  let
    label =
      jsonValueText(
        node,
        "label"
      )

    value =
      jsonValueText(
        node,
        "value"
      )


  if label.len == 0 or
     value.len == 0:

    return false


  field =
    ResultCardField(
      label:
        label,

      value:
        value
    )


  return true


proc parseResultSection(
  node: JsonNode,
  section: var ResultCardSection
): bool =

  if node.kind != JObject:
    return false


  let
    kind =
      jsonValueText(
        node,
        "kind"
      )

    title =
      jsonValueText(
        node,
        "title"
      )


  if kind.len == 0 or
     title.len == 0:

    return false


  if not node.hasKey(
    "content"
  ):
    return false


  let contentNode =
    node[
      "content"
    ]


  var
    content =
      ""

    items: seq[string] =
      @[]


  case contentNode.kind

  of JString:

    content =
      contentNode
        .getStr()


  of JArray:

    for itemNode in
        contentNode.items:

      if itemNode.kind ==
         JString:

        let item =
          itemNode
            .getStr()

        if item.len > 0:

          items.add(
            item
          )


  else:

    return false


  if kind == "list":

    if items.len == 0:
      return false

  else:

    if content.len == 0:
      return false


  section =
    ResultCardSection(
      kind:
        kind,

      title:
        title,

      content:
        content,

      items:
        items
    )


  return true


proc parseResultCard(
  node: JsonNode,
  card: var ResultCard
): bool =

  if node.kind != JObject:
    return false


  let
    schema =
      jsonValueText(
        node,
        "schema"
      )

    kind =
      jsonValueText(
        node,
        "kind"
      )

    title =
      jsonValueText(
        node,
        "title"
      )

    status =
      jsonValueText(
        node,
        "status"
      )


  if schema !=
     "result-card.v1":

    return false


  if kind.len == 0 or
     title.len == 0 or
     status.len == 0:

    return false


  var
    fields: seq[
      ResultCardField
    ] =
      @[]

    sections: seq[
      ResultCardSection
    ] =
      @[]


  if node.hasKey(
    "fields"
  ):

    let fieldsNode =
      node[
        "fields"
      ]


    if fieldsNode.kind ==
       JArray:

      for fieldNode in
          fieldsNode.items:

        var field =
          ResultCardField()


        if parseResultField(
             fieldNode,
             field
           ):

          fields.add(
            field
          )


  if node.hasKey(
    "sections"
  ):

    let sectionsNode =
      node[
        "sections"
      ]


    if sectionsNode.kind ==
       JArray:

      for sectionNode in
          sectionsNode.items:

        var section =
          ResultCardSection()


        if parseResultSection(
             sectionNode,
             section
           ):

          sections.add(
            section
          )


  card =
    ResultCard(
      schema:
        schema,

      kind:
        kind,

      title:
        title,

      status:
        status,

      fields:
        fields,

      sections:
        sections
    )


  return true


proc extractPresentations(
  data: JsonNode
): seq[
  ResultCard
] =

  result =
    @[]

  # A persisted approval decision supersedes the earlier proposal's
  # specialist presentation. Its execution result is the authority.
  if hasApprovalExecution(data):
    return approvalResultPresentations(data)


  if data.kind != JObject:
    return


  if not data.hasKey(
    "result"
  ):
    return


  let jobResult =
    data[
      "result"
    ]


  if jobResult.kind != JObject:
    return


  if not jobResult.hasKey(
    "results"
  ):
    return


  let specialistResults =
    jobResult[
      "results"
    ]


  if specialistResults.kind !=
     JArray:

    return


  for specialistResult in
      specialistResults.items:

    if specialistResult.kind !=
       JObject:

      continue


    if not specialistResult.hasKey(
      "presentation"
    ):
      continue


    let presentationNode =
      specialistResult[
        "presentation"
      ]


    if presentationNode.kind !=
       JObject:

      continue


    var card =
      ResultCard()


    if parseResultCard(
         presentationNode,
         card
       ):

      result.add(
        card
      )


proc findProviderAuthPrompt(data: JsonNode, depth = 0): string =
  ## Never inspect answer prose or model-chosen tool arguments. Only typed provider receipts can request setup.
  if depth > 8 or data.isNil:
    return ""
  if data.kind == JObject:
    let provider = jsonValueText(data, "provider")
    let errorCode = jsonValueText(data, "error_code")
    if errorCode == "not_configured" and provider in ["jira", "proxmox", "tailscale"]:
      return provider
    for key, value in data.pairs:
      result = findProviderAuthPrompt(value, depth + 1)
      if result.len > 0:
        return
  elif data.kind == JArray:
    var checked = 0
    for value in data.items:
      if checked >= 32: break
      inc checked
      result = findProviderAuthPrompt(value, depth + 1)
      if result.len > 0:
        return


proc extractAnswer(
  data: JsonNode
): string =

  if data.kind != JObject:
    return ""

  if not data.hasKey(
    "result"
  ):
    return ""


  let jobResult =
    data[
      "result"
    ]


  if jobResult.kind != JObject:
    return ""


  let answer =
    jsonValueText(
      jobResult,
      "answer"
    )


  if answer.len > 0:
    return answer


  return jsonValueText(
    jobResult,
    "value"
  )


import job_lifecycle

proc parseJobResponse(
  data: JsonNode
): JobResponse =

  validateJobV2(data)
  let proposal = parseToolProposal(data)
  result =
    JobResponse(
      jobId:
        jsonValueText(
          data,
          "job_id"
        ),

      status:
        jsonValueText(
          data,
          "status"
        ),

      workflowContract: (if data.hasKey("workflow_contract") and
        data["workflow_contract"].kind == JObject: data["workflow_contract"] else: nil),
      workflowContractHash: jsonValueText(data, "workflow_contract_hash"),

      selectedAgent:
        jsonValueText(
          data,
          "selected_agent"
        ),

      proposedTool:
        proposal.tool,

      proposal: proposal,

      answer:
        extractAnswer(
          data
        ),

      error:
        jsonValueText(
          data,
          "error"
        ),

      references:
        (if data.kind == JObject and data.hasKey("result") and data["result"].kind == JObject and
            data["result"].hasKey("references"): data["result"]["references"] else: nil),

      skills:
        (if data.kind == JObject and data.hasKey("result") and data["result"].kind == JObject and
            data["result"].hasKey("skills"): data["result"]["skills"] else: nil),

      handoverCredentialId: handoverCredential(data),

      providerAuthPrompt: findProviderAuthPrompt(data),

      presentations:
        extractPresentations(
          data
        )
    )


proc getSystemHealth*():
  Future[
    SystemHealthResponse
  ] {.async.} =

  let options =
    newFetchOptions(
      metod =
        HttpGet,

      mode =
        fmCors,

      credentials =
        fcOmit
    )


  let response =
    await sendRequest(
      frontendConfig.backendBaseUrl & "/api/health",
      options
    )


  if not response.ok:

    raise newException(
      ValueError,
      "Backend health returned HTTP " &
      $response.status &
      ": " &
      response.body
    )


  let data =
    decodeJson(
      response.body
    )


  if data.kind != JObject:

    raise newException(
      ValueError,
      "Backend health response must be a JSON object."
    )


  if jsonValueText(
       data,
       "status"
     ) !=
       "ok":

    raise newException(
      ValueError,
      "Backend health response is not healthy."
    )


  var
    aiReachable =
      false

    aiHealthy =
      false

    aiReady =
      false


  if data.hasKey(
    "ai_service"
  ):

    let aiService =
      data[
        "ai_service"
      ]


    if aiService.kind ==
       JObject:

      aiReachable =
        jsonValueBool(
          aiService,
          "reachable"
        )

      aiHealthy =
        jsonValueBool(
          aiService,
          "healthy"
        )

      aiReady =
        jsonValueBool(
          aiService,
          "ready"
        )


  result =
    SystemHealthResponse(
      backendConnected:
        true,

      # A backend from before this field says nothing about its database.
      databaseDown:
        data.hasKey("database") and not jsonValueBool(data["database"], "reachable"),

      aiReachable:
        aiReachable,

      aiHealthy:
        aiHealthy,

      aiReady:
        aiReady
    )


proc getIntegrationStatus*():
  Future[
    IntegrationStatusResponse
  ] {.async.} =

  let options =
    newFetchOptions(
      metod = HttpGet,
      mode = fmCors,
      credentials = fcInclude
    )

  let response =
    await sendRequest(
      frontendConfig.backendBaseUrl & "/api/v1/integrations",
      options
    )

  if not response.ok:
    raise newException(
      ValueError,
      "Integration status returned HTTP " & $response.status & ": " & response.body
    )

  let data = decodeJson(response.body)
  var openwrtConfigured = false

  if data.kind == JObject and data.hasKey("integrations"):
    let integrations = data["integrations"]
    if integrations.kind == JArray:
      for integration in integrations.items:
        if integration.kind == JObject and jsonValueText(integration, "id") == "openwrt":
          openwrtConfigured = jsonValueBool(integration, "configured")

  result = IntegrationStatusResponse(
    items: (if data.hasKey("integrations"): data["integrations"] else: newJArray()),
    openwrtConfigured: openwrtConfigured
  )


type
  ProxmoxReadFailed* = object of ValueError
    ## A failed overview read: `msg` is the stable code; the service may name
    ## the cause with a fixed reason and text (never the provider's own text).
    ## Not `message`: on the JS backend Exception.msg is exported as `message`.
    reason*, detail*: string

proc getProxmoxOverview*(): Future[JsonNode] {.async.} =
  let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
  let response = await sendRequest(
    frontendConfig.backendBaseUrl & "/api/v1/proxmox/overview",
    options
  )
  if not response.ok:
    var code, reason, message = ""
    try:
      let body = decodeJson(response.body)
      code = jsonValueText(body, "error")
      reason = jsonValueText(body, "reason")
      message = jsonValueText(body, "message")
    except CatchableError:
      discard
    if code in ["proxmox_not_configured", "proxmox_configuration_invalid", "proxmox_read_failed"]:
      let failure = newException(ProxmoxReadFailed, code)
      if reason.len in 1..64 and message.len in 1..300:
        failure.reason = reason
        failure.detail = message
      raise failure
    raise newException(ValueError, "Proxmox dashboard returned HTTP " & $response.status & ".")
  result = decodeJson(response.body)


type
  TailnetReadFailed* = object of ValueError
    ## A failed tailnet overview: `msg` is the stable code; `reason` and
    ## `detail` are the service's fixed cause and words, when it named them.
    reason*, detail*: string

proc getProxmoxHealth*(): Future[JsonNode] {.async.} =
  ## Backups and each node's physical disks. A failure raises ProxmoxReadFailed
  ## with the same stable codes as the overview.
  let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/proxmox/health", options)
  if not response.ok:
    var code, reason, message = ""
    try:
      let body = decodeJson(response.body)
      code = jsonValueText(body, "error")
      reason = jsonValueText(body, "reason")
      message = jsonValueText(body, "message")
    except CatchableError:
      discard
    if code in ["proxmox_not_configured", "proxmox_configuration_invalid", "proxmox_read_failed",
                "proxmox_dashboard_unavailable"]:
      let failure = newException(ProxmoxReadFailed, code)
      if reason.len in 1..64 and message.len in 1..300:
        failure.reason = reason
        failure.detail = message
      raise failure
    raise newException(ValueError, "Proxmox backups and disks returned HTTP " & $response.status & ".")
  result = decodeJson(response.body)

proc getTailnetOverview*(): Future[JsonNode] {.async.} =
  let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/tailnet/overview", options)
  if not response.ok:
    var code, reason, message = ""
    try:
      let body = decodeJson(response.body)
      code = jsonValueText(body, "error")
      reason = jsonValueText(body, "reason")
      message = jsonValueText(body, "message")
    except CatchableError:
      discard
    if code in ["tailnet_not_configured", "tailnet_read_failed", "tailnet_unavailable"]:
      let failure = newException(TailnetReadFailed, code)
      if reason.len in 1..64 and message.len in 1..300:
        failure.reason = reason
        failure.detail = message
      raise failure
    raise newException(ValueError, "The Tailscale overview returned HTTP " & $response.status & ".")
  result = decodeJson(response.body)


proc createJob*(
  chatId: string,
  message: string,
  csrfToken: string,
  submissionId: string,
  workflowContract: JsonNode = nil
): Future[
  JobCreateResponse
] {.async.} =
  ## Any error other than JobCreateRejectedError leaves the submission's
  ## outcome unknown: the job may exist even though no acknowledgement
  ## arrived.

  let headers =
    newHeaders()


  headers[
    "Content-Type"
  ] =
    "application/json"


  let payload = %*{
    "chat_id":
      chatId,

    "message":
      message,

    "submission_id": submissionId
  }

  if workflowContract != nil and workflowContract.kind != JNull:
    payload["workflow_contract"] = workflowContract


  headers[
    "X-CSRF-Token"
  ] =
    csrfToken


  let options =
    newFetchOptions(
      metod =
        HttpPost,

      body =
        ($payload).cstring,

      mode =
        fmCors,

      credentials =
        fcInclude,

      headers =
        headers
    )


  let response =
    await sendRequest(
      frontendConfig.backendBaseUrl & "/api/v1/jobs",
      options
    )


  if not response.ok:
    if response.status >= 400 and response.status < 500 and response.status != 408:
      raise newException(JobCreateRejectedError, publicApiError($response.status, response.body).msg)
    raise publicApiError(
      $response.status,
      response.body
    )


  let data =
    decodeJson(
      response.body
    )


  if data.kind != JObject or jsonValueText(data, "submission_id") != submissionId or
      jsonValueText(data, "job_id").len == 0 or jsonValueText(data, "status") notin publicJobStates:
    raise newException(ValueError, "The response did not confirm this saved submission.")

  var confirmedHash = ""
  if workflowContract != nil and workflowContract.kind != JNull:
    if not data.hasKey("workflow_contract") or data["workflow_contract"] != workflowContract or
        not data.hasKey("workflow_contract_hash") or data["workflow_contract_hash"].kind != JString:
      raise newException(ValueError, "The response did not confirm the reviewed required operations.")
    confirmedHash = data["workflow_contract_hash"].getStr
    if confirmedHash.len != 64:
      raise newException(ValueError, "The response did not confirm the reviewed required operations.")
    for ch in confirmedHash:
      if ch notin {'0'..'9', 'a'..'f'}:
        raise newException(ValueError, "The response did not confirm the reviewed required operations.")

  result =
    JobCreateResponse(
      jobId:
        data[
          "job_id"
        ].getStr(),

      status:
        data[
          "status"
        ].getStr(),

      submissionId: submissionId,
      workflowContract: workflowContract,
      workflowContractHash: confirmedHash
    )


proc getJob*(
  jobId: string
): Future[
  JobResponse
] {.async.} =

  let options =
    newFetchOptions(
      metod =
        HttpGet,

      mode =
        fmCors,

      credentials =
        fcInclude
    )


  let response =
    await sendRequest(
      frontendConfig.backendBaseUrl & "/api/v2/jobs/" & jobId,
      options
    )


  if not response.ok:

    raise publicApiError(
      $response.status,
      response.body
    )


  let data =
    decodeJson(
      response.body
    )


  result =
    parseJobResponse(
      data
    )


proc decideJob*(
  jobId: string,
  csrfToken: string,
  decision: JobDecision,
  approvalId: string,
  confirmName = ""
): Future[
  JobResponse
] {.async.} =

  let headers =
    newHeaders()

  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrfToken

  let options =
    newFetchOptions(
      metod =
        HttpPost,

      body =
        cstring($decisionPayload(approvalId, confirmName)),

      mode =
        fmCors,

      credentials =
        fcInclude,

      headers =
        headers
    )


  let response =
    await sendRequest(
      frontendConfig.backendBaseUrl & decisionPath(jobId, decision),
      options
    )


  if not response.ok:

    raise publicApiError(
      $response.status,
      response.body
    )


  let data =
    decodeJson(
      response.body
    )


  result =
    parseJobResponse(
      data
    )


proc cancelJob*(jobId, csrfToken: string): Future[JobResponse] {.async.} =
  ## Stops a queued or running request (Phoenix records it first).
  let headers = newHeaders()
  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrfToken
  let options = newFetchOptions(
    metod = HttpPost,
    body = cstring("{}"),
    mode = fmCors,
    credentials = fcInclude,
    headers = headers
  )
  let response = await sendRequest(frontendConfig.backendBaseUrl & cancelPath(jobId), options)
  if not response.ok:
    raise publicApiError($response.status, response.body)
  result = parseJobResponse(decodeJson(response.body))


proc sendJobFeedback*(
  jobId, identity, note, correction, csrfToken: string
) {.async.} =
  ## Saves the user's feedback on a task for review (FR-089).
  let headers = newHeaders()
  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrfToken
  let options = newFetchOptions(
    metod = HttpPost,
    body = cstring($feedbackPayload(identity, note, correction)),
    mode = fmCors,
    credentials = fcInclude,
    headers = headers
  )
  let response = await sendRequest(frontendConfig.backendBaseUrl & feedbackPath(jobId), options)
  if not response.ok:
    raise publicApiError($response.status, response.body)


proc revealTemporaryCredential*(
  jobId, credentialId, password, csrfToken: string
): Future[RevealedCredential] {.async.} =
  ## Asks the backend to reveal an approved request's temporary password once,
  ## after confirming the signed-in user's own password. Nothing is stored here.
  let headers = newHeaders()
  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrfToken
  let options = newFetchOptions(
    metod = HttpPost,
    body = cstring($revealPayload(password)),
    mode = fmCors,
    credentials = fcInclude,
    headers = headers
  )
  let response = await sendRequest(frontendConfig.backendBaseUrl & revealPath(jobId, credentialId), options)
  if not response.ok:
    raise publicApiError($response.status, response.body)
  result = parseRevealed(decodeJson(response.body))
