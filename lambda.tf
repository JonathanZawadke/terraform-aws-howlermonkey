locals {
  allowed_account_ids = length(var.allowed_account_ids) > 0 ? var.allowed_account_ids : [data.aws_caller_identity.current.account_id]

  # pushes go directly to fcm (firebase key in this account) or, with push_relay_url, through the relay.
  # the relay needs no key: requests are signed with the lambda role and may only call its POST /send.
  use_relay     = var.push_relay_url != null
  relay_parts   = local.use_relay ? regex("^https://([a-z0-9]+)\\.execute-api\\.([a-z0-9-]+)\\.amazonaws\\.com/([A-Za-z0-9_-]+)", var.push_relay_url) : []
  relay_arn     = local.use_relay ? "arn:${data.aws_partition.current.partition}:execute-api:${local.relay_parts[1]}:*:${local.relay_parts[0]}/${local.relay_parts[2]}/POST/send" : null
  fcm_param_arn = "arn:${data.aws_partition.current.partition}:ssm:${local.region}:${data.aws_caller_identity.current.account_id}:parameter/${trimprefix(var.fcm_service_account_parameter, "/")}"

  push_env = local.use_relay ? {
    PUSH_RELAY_URL = var.push_relay_url
    } : {
    FCM_PARAMETER_NAME = var.fcm_service_account_parameter
  }

  common_env = merge(local.push_env, {
    TABLE_NAME         = aws_dynamodb_table.main.name
    INCIDENT_TTL_DAYS  = tostring(var.incident_retention_days)
    ESCALATION_SECONDS = tostring(var.escalation_seconds)
    PAGING_CAP_SECONDS = tostring(var.paging_cap_hours * 3600)
  })

  functions = {
    api = {
      timeout = 15
      # only the hash reaches the lambda, the code itself is a tofu output
      env = merge(local.common_env, { SETUP_CODE_HASH = sha256(random_password.setup_code.result) })
    }
    webhook = {
      timeout = 20
      # the webhook starts the paging workflow; the arn is built to avoid a cycle with the state machine
      env = merge(local.common_env, {
        STATE_MACHINE_ARN   = local.state_machine_arn
        ALLOWED_ACCOUNT_IDS = join(",", local.allowed_account_ids)
      })
    }
    notify = {
      timeout = 30
      env     = local.common_env
    }
  }
}

# needed to create a team, so a known server url does not let strangers use the backend.
# rotate with: tofu apply -replace=random_password.setup_code
resource "random_password" "setup_code" {
  length  = 20
  special = false
  lower   = false
}

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.functions
  name              = "/aws/lambda/${var.name_prefix}-${each.key}"
  retention_in_days = var.log_retention_days

  tags = local.tags
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  for_each           = local.functions
  name               = "${var.name_prefix}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json

  tags = local.tags
}

data "aws_iam_policy_document" "lambda" {
  for_each = local.functions

  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda[each.key].arn}:*"]
  }

  statement {
    sid = "Table"
    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:UpdateItem",
      "dynamodb:DeleteItem",
      "dynamodb:BatchWriteItem",
      "dynamodb:Query",
      "dynamodb:ConditionCheckItem",
    ]
    resources = [aws_dynamodb_table.main.arn]
  }

  dynamic "statement" {
    for_each = local.use_relay ? [] : [local.fcm_param_arn]
    content {
      sid       = "FcmServiceAccount"
      actions   = ["ssm:GetParameter"]
      resources = [statement.value]
    }
  }

  dynamic "statement" {
    for_each = !local.use_relay && var.fcm_parameter_kms_key_arn != null ? [var.fcm_parameter_kms_key_arn] : []
    content {
      sid       = "FcmServiceAccountKey"
      actions   = ["kms:Decrypt"]
      resources = [statement.value]
    }
  }

  dynamic "statement" {
    for_each = local.use_relay ? [local.relay_arn] : []
    content {
      sid       = "PushRelay"
      actions   = ["execute-api:Invoke"]
      resources = [statement.value]
    }
  }

  dynamic "statement" {
    for_each = each.key == "webhook" ? [local.state_machine_arn] : []
    content {
      sid       = "StartPaging"
      actions   = ["states:StartExecution"]
      resources = [statement.value]
    }
  }
}

resource "aws_iam_role_policy" "lambda" {
  for_each = local.functions
  name     = "${var.name_prefix}-${each.key}"
  role     = aws_iam_role.lambda[each.key].id
  policy   = data.aws_iam_policy_document.lambda[each.key].json
}

resource "aws_lambda_function" "fn" {
  for_each      = local.functions
  function_name = "${var.name_prefix}-${each.key}"
  role          = aws_iam_role.lambda[each.key].arn
  runtime       = var.lambda_runtime
  architectures = ["arm64"]
  handler       = "index.handler"
  memory_size   = 256
  timeout       = each.value.timeout
  # prebuilt by `npm run package` in backend/ (locally) or the infra release workflow (published module)
  filename         = "${path.module}/dist/${each.key}.zip"
  source_code_hash = filebase64sha256("${path.module}/dist/${each.key}.zip")
  tags             = local.tags

  environment {
    variables = each.value.env
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.lambda[each.key].name
  }

  depends_on = [aws_iam_role_policy.lambda]
}
