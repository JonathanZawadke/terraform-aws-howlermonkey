# the alarm tool must never fail silently: its own failures go to the operator by email
resource "aws_sns_topic" "ops" {
  name = "${var.name_prefix}-ops-alarms"

  tags = local.tags
}

resource "aws_sns_topic_subscription" "ops_email" {
  topic_arn = aws_sns_topic.ops.arn
  protocol  = "email"
  endpoint  = var.operator_email
}

locals {
  ops_alarms = merge(
    { for name, fn in aws_lambda_function.fn : "lambda-${name}-errors" => {
      description = "Lambda ${fn.function_name} failed. For notify this can mean that an alarm could not be delivered."
      namespace   = "AWS/Lambda"
      metric      = "Errors"
      dimensions  = { FunctionName = fn.function_name }
    } },
    { for name, fn in aws_lambda_function.fn : "lambda-${name}-throttles" => {
      description = "Lambda ${fn.function_name} was throttled."
      namespace   = "AWS/Lambda"
      metric      = "Throttles"
      dimensions  = { FunctionName = fn.function_name }
    } },
    { for metric in ["ExecutionsFailed", "ExecutionsTimedOut", "ExecutionsAborted"] : "paging-${lower(metric)}" => {
      description = "A paging workflow ended abnormally (${metric}). Paging for that incident has stopped."
      namespace   = "AWS/States"
      metric      = metric
      dimensions  = { StateMachineArn = aws_sfn_state_machine.paging.arn }
    } },
    {
      "api-5xx" = {
        description = "The HowlerMonkey API returned server errors."
        namespace   = "AWS/ApiGateway"
        metric      = "5xx"
        dimensions  = { ApiId = aws_apigatewayv2_api.main.id }
      }
    },
  )
}

resource "aws_cloudwatch_metric_alarm" "ops" {
  for_each            = local.ops_alarms
  alarm_name          = "${var.name_prefix}-${each.key}"
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  dimensions          = each.value.dimensions
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.ops.arn]
  ok_actions          = [aws_sns_topic.ops.arn]

  tags = local.tags
}
