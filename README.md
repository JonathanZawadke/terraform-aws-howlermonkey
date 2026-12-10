# HowlerMonkey backend: OpenTofu module

Deploys the HowlerMonkey backend into your AWS account: DynamoDB table, Lambdas (api, webhook, notify),
API Gateway HTTP API, Step Functions paging workflow and self-monitoring alarms. The Lambda code is included in the
module as prebuilt zips, you need no Node.js and no build step.

## Usage

```hcl
provider "aws" {
  region = "eu-central-1"
}

module "howlermonkey" {
  source = "git::https://github.com/JonathanZawadke/terraform-aws-howlermonkey.git?ref=v1.0.0"

  operator_email = "oncall-ops@company.example"

  # pushes through the public HowlerMonkey relay, no Firebase key needed in your account
  push_relay_url = "https://<id>.execute-api.<region>.amazonaws.com/v1"
}

output "api_url" {
  value = module.howlermonkey.api_url
}

output "setup_code" {
  value     = module.howlermonkey.setup_code
  sensitive = true
}
```

```bash
tofu init
tofu apply
tofu output -raw api_url       # enter it in the app under "Other server"
tofu output -raw setup_code    # needed in the app to create a team
```

Confirm the SNS subscription mail sent to `operator_email`, otherwise you get no alarms about the backend itself.

Requirements: OpenTofu 1.8+ (or Terraform 1.8+), AWS provider 6.x. The module configures no provider and no
state backend, so region, credentials and remote state are up to you. Use a remote state backend for anything
beyond a test: the state holds the setup code.

## Push delivery

- **Relay** (recommended): set `push_relay_url`. The Lambdas sign their requests with their own IAM role, there is
  no key to manage.
- **Directly to FCM**: leave `push_relay_url` unset and store a Firebase service account JSON
  (role "Firebase Cloud Messaging API Admin" only) as SecureString in SSM, in the region you deploy to:

  ```bash
  aws ssm put-parameter --name /howlermonkey/fcm-service-account --type SecureString \
    --value file://service-account.json
  ```

  The key never enters the tofu state. With a customer managed KMS key set `fcm_parameter_kms_key_arn`.

## Inputs

| name | description | default |
|------|-------------|---------|
| `operator_email` | Receives self-monitoring alarms (Lambda errors, failed paging workflows, API 5xx). **Required.** | |
| `name_prefix` | Prefix for all resource names, allows several stacks in one account. | `"howlermonkey"` |
| `push_relay_url` | Base URL of a push relay. `null` sends pushes directly to FCM. | `null` |
| `fcm_service_account_parameter` | SSM SecureString parameter with the Firebase service account JSON (direct FCM only). | `"/howlermonkey/fcm-service-account"` |
| `fcm_parameter_kms_key_arn` | Customer managed KMS key of that parameter. `null` for the default aws/ssm key. | `null` |
| `allowed_account_ids` | AWS accounts whose SNS topics may send alarms. Empty means only the account of the stack. | `[]` |
| `escalation_seconds` | An incident nobody accepted within this time alerts the whole team. | `600` |
| `page_interval_seconds` | Time between repeated alerts while an incident is open (min. 30). | `120` |
| `paging_cap_hours` | Paging stops after this many hours and the incident is marked unanswered. | `24` |
| `incident_retention_days` | Incidents are deleted after this many days. | `30` |
| `log_retention_days` | Retention of all CloudWatch log groups. | `30` |
| `api_throttle_rate` | Steady state requests per second for the whole HTTP API. | `20` |
| `api_throttle_burst` | Burst requests for the whole HTTP API. | `40` |
| `lambda_runtime` | Node.js Lambda runtime. | `"nodejs24.x"` |
| `deletion_protection` | Protect the DynamoDB table against deletion. Recommended for production. | `false` |
| `tags` | Additional tags for all taggable resources (`app` and `stack` are always set). | `{}` |

## Outputs

| name | description |
|------|-------------|
| `api_url` | Base URL of the HTTP API, entered in the app. |
| `setup_code` | Needed in the app to create a team (sensitive). Rotate with `tofu apply -replace='module.howlermonkey.random_password.setup_code'`. |
| `table_name` | DynamoDB table. |
| `state_machine_arn` | Paging workflow. |
| `ops_alarm_topic_arn` | SNS topic of the self-monitoring alarms. |
| `log_groups` | CloudWatch log groups by component. |
| `push_mode` | `relay` or `fcm`. |
| `allowed_account_ids` | AWS accounts whose SNS topics may send alarms. |

## Alarm sources

Each team gets its webhook URL when it is created in the app. Subscribe it to the SNS topics your CloudWatch alarms
use (ALARM and OK actions). Topics in other AWS accounts work once their account id is in `allowed_account_ids`.

## Upgrading

Change `?ref=` to the new version and run `tofu init -upgrade && tofu apply`. Read the release notes first:
a new major version may replace resources.
