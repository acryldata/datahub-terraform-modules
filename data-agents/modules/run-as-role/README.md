# data-agents/modules/run-as-role

A per-agent **run-as role** for DataHub Data Agents. The universal runtime (see [the data-agents module](../..)) runs every agent with one execution role. For an agent that needs an AWS identity of its own, for example to read one of your S3 buckets, create a run-as role with this module and set it as the agent's "Run as role" in DataHub. At the start of each of that agent's sessions, the runtime assumes the role and the agent uses its credentials.

You decide what the role can do: pass `inline_policies` and/or `managed_policy_arns`. Optionally cap it with a permissions boundary of your own (`permissions_boundary_arn`); don't use the foundation's agent boundary, which allows no access to your data.

## Bedrock model access

The agent's model calls run as this role too: once the runtime assumes it, the agent calls Bedrock with the role's credentials for the whole run, and so does every tool it starts. The role therefore needs `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the models the agent uses, besides whatever the agent itself needs.

The module adds that as the inline policy `bedrock-invoke-models` (`bedrock_model_access`, on by default). By default it allows the same models as the universal execution role:

- `arn:aws:bedrock:*::foundation-model/*`
- `arn:aws:bedrock:*:<account>:inference-profile/*`
- `arn:aws:bedrock:*:<account>:application-inference-profile/*`

To narrow it, set `bedrock_model_arns` to the agent's inference profiles and their foundation models. A cross-region inference profile routes to its foundation models in several regions, so keep a `*` region on those. If you set `permissions_boundary_arn`, the boundary must allow these actions too. Set `bedrock_model_access = false` only if you grant model access another way.

## Trust policy

For agent `s3-reader`, the role trusts:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "UniversalRuntimeSessionsOfThisAgent",
      "Effect": "Allow",
      "Principal": { "AWS": "arn:aws:iam::<account>:role/dpa/<region>/dpa-<region>-universal-exec" },
      "Action": "sts:AssumeRole",
      "Condition": {
        "StringLike":   { "aws:AgentCoreRuntimeSourceSid": "s3-reader.*" },
        "StringEquals": { "sts:RoleSessionName": "${aws:AgentCoreRuntimeSourceSid}" }
      }
    }
  ]
}
```

- **Principal:** only the universal runtime's execution role.
- **`aws:AgentCoreRuntimeSourceSid` StringLike `<agent_key>.*`:** AgentCore sets this key to the runtime session id of the calling session. DataHub starts every session of an agent with the id `<agent_key>.<id>`, so only that agent's sessions match. A session of another agent is denied.
- **`sts:RoleSessionName` equals `${aws:AgentCoreRuntimeSourceSid}`:** the role session must be named after the runtime session. Your CloudTrail then shows `assumed-role/<role>/<agent_key>.<id>` for everything the agent does, so each action traces to one run.

Because the runtime session id is also the role session name, `<agent_key>.<id>` must fit in 64 characters, the AWS limit for a role session name.

The role is named `<prefix>-<region>-run-as-<agent_key>` unless you set `name`, and lives under `/<prefix>/<region>/run-as/`, the only path the universal execution role may assume roles from. The module reads the prefix and region from `universal_exec_role_arn`. Its maximum session is one hour, the AWS limit for a role assumed from another role session; the runtime refreshes the credentials before they expire.

## Usage

```hcl
module "run_as_s3_reader" {
  source = "github.com/acryldata/datahub-terraform-modules//data-agents/modules/run-as-role?ref=<tag>"

  agent_key               = "s3-reader"
  universal_exec_role_arn = module.data_agents.universal_exec_role_arn
  inline_policies = {
    s3-reader = data.aws_iam_policy_document.s3_reader.json
  }
}
```

If the foundation is managed elsewhere (another Terraform state, for example), pass its `universal_exec_role_arn` output, `arn:aws:iam::<account>:role/<name_prefix>/<region>/<name_prefix>-<region>-universal-exec`; see [example/](example).

The trust policy names the execution role, so IAM pins it to that role's unique ID. If the execution role is ever recreated (for example, by unsetting and then setting `base_image_uri`), apply your run-as roles again so they trust the new one.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.4 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_iam_role.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.bedrock](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_policy_document.bedrock](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.trust](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_agent_key"></a> [agent\_key](#input\_agent\_key) | Key of the DataHub agent that may use this role, as shown in the agent's settings in DataHub. Only runtime sessions of this agent (session ids "<agent\_key>.<id>") can assume the role. | `string` | n/a | yes |
| <a name="input_bedrock_model_access"></a> [bedrock\_model\_access](#input\_bedrock\_model\_access) | Allow the role to invoke Bedrock models (bedrock:InvokeModel and bedrock:InvokeModelWithResponseStream on bedrock\_model\_arns). The agent's model calls run as this role, so turn it off only if you grant model access another way, e.g. in managed\_policy\_arns. | `bool` | `true` | no |
| <a name="input_bedrock_model_arns"></a> [bedrock\_model\_arns](#input\_bedrock\_model\_arns) | Model ARNs the role may invoke: the inference profiles and foundation models the agent uses. Defaults to any foundation model in any region plus this account's inference profiles and application inference profiles, the same as the universal execution role. A cross-region inference profile needs its foundation models in every region it routes to (use a * region). | `list(string)` | `null` | no |
| <a name="input_inline_policies"></a> [inline\_policies](#input\_inline\_policies) | Inline permissions policies for what this agent may do as this role, e.g. read one S3 bucket: a map of policy name to policy JSON. Keys must be known at plan time; values may come from resources created in the same apply. | `map(string)` | `{}` | no |
| <a name="input_managed_policy_arns"></a> [managed\_policy\_arns](#input\_managed\_policy\_arns) | Managed policies to attach to the role: a map of any static key to policy ARN. Keys must be known at plan time; values may come from resources created in the same apply. | `map(string)` | `{}` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the role. Defaults to "<prefix>-<region>-run-as-<agent\_key>". IAM role names are unique per account and at most 64 characters. | `string` | `null` | no |
| <a name="input_permissions_boundary_arn"></a> [permissions\_boundary\_arn](#input\_permissions\_boundary\_arn) | Optional permissions boundary of your own for the role. Don't use the foundation's agent boundary: it allows no access to your data, so it would cancel what the role is for. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for the role. | `map(string)` | `{}` | no |
| <a name="input_universal_exec_role_arn"></a> [universal\_exec\_role\_arn](#input\_universal\_exec\_role\_arn) | ARN of the universal runtime's execution role: the data-agents module's universal\_exec\_role\_arn output. | `string` | n/a | yes |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_bedrock_policy_json"></a> [bedrock\_policy\_json](#output\_bedrock\_policy\_json) | The role's Bedrock model policy, or null when bedrock\_model\_access is false. |
| <a name="output_role_arn"></a> [role\_arn](#output\_role\_arn) | ARN of the run-as role. Paste it into the agent's "Run as role" setting in DataHub. |
| <a name="output_role_name"></a> [role\_name](#output\_role\_name) | Name of the run-as role. |
| <a name="output_trust_policy_json"></a> [trust\_policy\_json](#output\_trust\_policy\_json) | The role's trust policy. |
<!-- END_TF_DOCS -->
