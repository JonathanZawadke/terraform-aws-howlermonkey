locals {
  state_machine_name = "${var.name_prefix}-paging"
  state_machine_arn  = "arn:${data.aws_partition.current.partition}:states:${local.region}:${data.aws_caller_identity.current.account_id}:stateMachine:${local.state_machine_name}"
  # built from the name, not taken from the lambda: otherwise every code update of notify defers the policy
  # document below to apply time and the plan shows a policy change that is none
  notify_function_arn = "arn:${data.aws_partition.current.partition}:lambda:${local.region}:${data.aws_caller_identity.current.account_id}:function:${var.name_prefix}-notify"

  notify_task = {
    Type     = "Task"
    Resource = "arn:${data.aws_partition.current.partition}:states:::lambda:invoke"
    Retry = [{
      ErrorEquals     = ["States.ALL"]
      IntervalSeconds = 3
      MaxAttempts     = 2
      BackoffRate     = 2
    }]
  }

  notify_payload = {
    "teamId.$"     = "$.teamId"
    "incidentId.$" = "$.incidentId"
  }

  # one execution per incident: alert, wait, check; escalate once after escalation_seconds, stop at the cap
  paging_definition = {
    Comment        = "HowlerMonkey paging for one incident"
    StartAt        = "SendAlert"
    TimeoutSeconds = var.paging_cap_hours * 3600 + 3600
    States = {
      SendAlert = merge(local.notify_task, {
        Parameters = {
          FunctionName = aws_lambda_function.fn["notify"].arn
          Payload      = merge(local.notify_payload, { action = "page" })
        }
        ResultSelector = { "status.$" = "$.Payload.status" }
        ResultPath     = "$.page"
        # a failed delivery must not end the paging: the error alarm fires and the loop goes on
        Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.pageError", Next = "WaitBeforeCheck" }]
        Next  = "WaitBeforeCheck"
      })
      WaitBeforeCheck = {
        Type    = "Wait"
        Seconds = var.page_interval_seconds
        Next    = "CheckStatus"
      }
      CheckStatus = merge(local.notify_task, {
        Parameters = {
          FunctionName = aws_lambda_function.fn["notify"].arn
          Payload      = merge(local.notify_payload, { action = "check" })
        }
        ResultSelector = {
          "status.$"   = "$.Payload.status"
          "escalate.$" = "$.Payload.escalate"
          "giveUp.$"   = "$.Payload.giveUp"
        }
        ResultPath = "$.check"
        Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.checkError", Next = "SendAlert" }]
        Next       = "Decide"
      })
      Decide = {
        Type = "Choice"
        Choices = [
          { Not = { Variable = "$.check.status", StringEquals = "open" }, Next = "Done" },
          { Variable = "$.check.giveUp", BooleanEquals = true, Next = "GiveUp" },
          { Variable = "$.check.escalate", BooleanEquals = true, Next = "Escalate" },
        ]
        Default = "SendAlert"
      }
      Escalate = merge(local.notify_task, {
        Parameters = {
          FunctionName = aws_lambda_function.fn["notify"].arn
          Payload      = merge(local.notify_payload, { action = "escalate" })
        }
        ResultPath = null
        Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.escalateError", Next = "SendAlert" }]
        Next       = "SendAlert"
      })
      GiveUp = merge(local.notify_task, {
        Parameters = {
          FunctionName = aws_lambda_function.fn["notify"].arn
          Payload      = merge(local.notify_payload, { action = "giveUp" })
        }
        ResultPath = null
        Next       = "Done"
      })
      Done = { Type = "Succeed" }
    }
  }
}

data "aws_iam_policy_document" "states_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["states.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "paging" {
  name               = local.state_machine_name
  assume_role_policy = data.aws_iam_policy_document.states_assume.json

  tags = local.tags
}

data "aws_iam_policy_document" "paging" {
  statement {
    sid       = "InvokeNotify"
    actions   = ["lambda:InvokeFunction"]
    resources = [local.notify_function_arn, "${local.notify_function_arn}:*"]
  }

  # step functions log delivery needs these account level actions
  statement {
    sid = "Logs"
    actions = [
      "logs:CreateLogDelivery",
      "logs:GetLogDelivery",
      "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery",
      "logs:ListLogDeliveries",
      "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies",
      "logs:DescribeLogGroups",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "paging" {
  name   = local.state_machine_name
  role   = aws_iam_role.paging.id
  policy = data.aws_iam_policy_document.paging.json
}

resource "aws_cloudwatch_log_group" "paging" {
  name              = "/aws/vendedlogs/states/${local.state_machine_name}"
  retention_in_days = var.log_retention_days

  tags = local.tags
}

resource "aws_sfn_state_machine" "paging" {
  name       = local.state_machine_name
  type       = "STANDARD"
  role_arn   = aws_iam_role.paging.arn
  definition = jsonencode(local.paging_definition)

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.paging.arn}:*"
    include_execution_data = false
    level                  = "ERROR"
  }

  depends_on = [aws_iam_role_policy.paging]

  tags = local.tags
}
