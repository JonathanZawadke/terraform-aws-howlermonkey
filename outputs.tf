output "api_url" {
  description = "Base URL of the HTTP API. Build the app with --dart-define=API_BASE_URL=<this value>."
  value       = aws_apigatewayv2_api.main.api_endpoint
}

output "table_name" {
  value = aws_dynamodb_table.main.name
}

output "state_machine_arn" {
  value = aws_sfn_state_machine.paging.arn
}

output "ops_alarm_topic_arn" {
  description = "Self-monitoring alarms are sent here. The email subscription must be confirmed once."
  value       = aws_sns_topic.ops.arn
}

output "log_groups" {
  value = merge(
    { for name, group in aws_cloudwatch_log_group.lambda : name => group.name },
    { paging = aws_cloudwatch_log_group.paging.name, api_access = aws_cloudwatch_log_group.api_access.name },
  )
}

output "setup_code" {
  description = "Needed in the app to create a team. Show it with: tofu output -raw setup_code"
  value       = random_password.setup_code.result
  sensitive   = true
}

output "push_mode" {
  description = "fcm: pushes go directly to firebase. relay: pushes go through push_relay_url."
  value       = local.use_relay ? "relay" : "fcm"
}

output "allowed_account_ids" {
  description = "AWS accounts whose SNS topics may send alarms."
  value       = local.allowed_account_ids
}
