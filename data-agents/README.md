# data-agents

Installs the DataHub Data Agents foundation in your AWS account: one Amazon Bedrock AgentCore runtime that runs every DataHub agent you enable, and the narrow roles DataHub needs to run it. Install it once per account and region.

This is the Terraform alternative to the CloudFormation quick-create link on DataHub's account linking page. Both install the same resources (see "Two implementations").

## What it installs

Every resource is a native Terraform resource. `<p>` is `name_prefix` (default `dpa`) and `<r>` is the region.

- **Universal runtime** `<p>_universal`: an AgentCore runtime (platform V2, ARM64, `PUBLIC` network, HTTP) running DataHub's `data-agents/universal` image by digest. It runs every DataHub agent; DataHub picks the agent for each session.
- **Endpoints** `stable` and `previous`. DataHub always invokes `stable`; `previous` keeps the last good version warm for an instant rollback.
- **Execution role** `<p>-<r>-universal-exec`, under the agent boundary. It may pull `data-agents/*` images from DataHub's registry, write its own logs, traces and metrics, invoke Bedrock models, and assume [run-as roles](modules/run-as-role) under `/<p>/<r>/run-as/`.
- **Agent boundary** `<p>-<r>-agent-exec-boundary`: the most any agent execution role can ever do, whatever its own policy says.
- **Deployer role** `<p>-<r>-deployer` and its policy `<p>-<r>-agent-deployer`, trusting DataHub's manager role with your `external_id`. See below for exactly what it can do.
- **Invoke resource policies** on the runtime and both endpoints: DataHub's manager role may invoke and stop sessions, only from a session tagged with your `tenant_id`. The `DEFAULT` endpoint has no policy.
- **Supporting resources:** two private, versioned S3 buckets (`<p>-artifacts-<account>-<r>` and `<p>-tfstate-<account>-<r>`), the shared memory execution role `<p>-<r>-memory-exec`, and (only if `enable_transaction_search`) the account's X-Ray Transaction Search setting.

Terraform creates the endpoints only after the runtime's first version is ready, so no extra resource is needed for that ordering.

### What DataHub can and cannot do in your account

With the deployer role, DataHub can **only**:

- read and update the `<p>_universal` runtime and its endpoints, which is how it rolls the runtime to a new DataHub-published image and moves `stable`/`previous`;
- pass the universal execution role to AgentCore;
- read the deployer role itself (to see the installed foundation version).

Everything else is explicitly denied, including creating or deleting runtimes, endpoints or IAM roles, changing resource policies, listing other runtimes, and invoking.

With the invoke resource policies, DataHub's manager role can invoke and stop sessions on `stable` and `previous` of this runtime only, for your tenant only.

Every image roll is an `UpdateAgentRuntime` call in your CloudTrail. The runtime's execution role can only pull from DataHub's `data-agents/*` repositories, so the image DataHub sets is always one DataHub published. The module ignores later changes to the runtime's image and the endpoints' versions, so a `terraform apply` never undoes a roll.

## Two implementations

The same foundation also exists as a CloudFormation template, [template.yaml](template.yaml). DataHub publishes it unchanged as `v<N>/template.yaml` for the quick-create link (the `published_template_url` output). Both must create the same resources, names, policies and tags, and report the same `foundation_version` (the module reads it from the template).

[scripts/check_parity.sh](scripts/check_parity.sh) checks that. It renders the template for fixed inputs ([scripts/render_template.py](scripts/render_template.py), saved as `tests/expected.json`), then runs [tests/parity.tftest.hcl](tests/parity.tftest.hcl) against a mocked AWS provider, comparing every name, path, policy document, trust policy, runtime setting and tag. Run it after changing either side, and regenerate `tests/expected.json` when the template changes:

```sh
python3 scripts/render_template.py > tests/expected.json   # needs PyYAML
scripts/check_parity.sh                                     # needs Terraform >= 1.7, no AWS access
```

The differences, on purpose:

- **Runtime waiter.** The template adds `<p>-<r>-runtime-waiter`, a small Lambda function, its role and log group, used once at stack create. CloudFormation hands the runtime's id to the endpoints while its first version is still being created, so they would fail and roll the stack back. Terraform waits for the runtime itself.
- **Tags on managed policies.** CloudFormation doesn't copy stack tags to the two IAM managed policies; the module puts `tags` on them like on everything else.
- **Uninstall.** The template retains both buckets and the agent boundary when the stack is deleted. `terraform destroy` deletes them, and fails on a bucket that isn't empty.

## Usage

Copy the values from DataHub's account linking page:

```hcl
module "data_agents" {
  source = "github.com/acryldata/datahub-terraform-modules//data-agents?ref=<tag>"

  datahub_manager_role_arn = "<from DataHub>"
  external_id              = "<from DataHub>"
  tenant_id                = "<from DataHub>"
  base_image_uri           = "<from DataHub>"
}
```

Then paste the outputs `deployer_role_arn`, `runtime_arn`, `stable_endpoint_arn`, `previous_endpoint_arn` and `foundation_version` into the account linking page. See [example/](example) for a full configuration, including a run-as role.

The identity applying the module needs permission to create everything above: IAM roles and managed policies with names, S3 buckets, AgentCore runtimes, endpoints and resource policies.

### Installing before the runtime

`base_image_uri` may be left unset. The module then installs everything except the universal runtime, its execution role, endpoints and invoke policies, and the runtime outputs are null. Set `base_image_uri` later to create them. Unsetting it again deletes them.

### Run-as roles

Most agents need no AWS identity of their own. For one that does (for example, to read one of your S3 buckets), create a run-as role with [modules/run-as-role](modules/run-as-role) and set it on the agent in DataHub. Only that agent's sessions can assume it. The agent's Bedrock model calls run as that role too, so the submodule also grants model access by default (`bedrock_model_access`).

### Network mode

This release creates a `PUBLIC` runtime only, like template version 3. `network_mode = "VPC"` with `vpc_config` is accepted, but fails at plan until a release (and template version) that supports VPC networking.

### Several regions or tenants

- **Another region:** DataHub's base image is available in `us-west-2` only for now, and the runtime pulls it from its own region. Ask DataHub before installing in another region. Once the image is available there, apply the module again with a provider (or `region`) for that region and the `base_image_uri` DataHub gives you for it. Names include the region, so the same `name_prefix` works.
- **Another tenant in the same account and region:** apply it again with another `name_prefix`. Each install has one `external_id` and one `tenant_id`.

## Upgrading

When DataHub announces a new foundation version, bump the module `ref` to the release that carries it and apply. Read the plan: each resource change shows as its own diff.

Leave `base_image_uri` alone unless DataHub asks you to change it. DataHub rolls the runtime's image after install, and the module ignores the image after create.

## Tags

`tags` and the AWS provider's `default_tags` go on every resource. IAM allows fewer characters in tags than some other services: only letters, digits, spaces and `_ . : / = + - @`. A comma, parentheses or `&` would fail, so the module drops those characters from tag keys and values; for example, `runtime, deployer` becomes `runtime deployer`. The cleaned-up value overrides the provider's default tag on each resource.

## Uninstalling

`terraform destroy` deletes everything. It fails on a bucket that still holds objects, so empty the buckets first if you mean to delete them.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.68 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | 6.74.0 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_bedrockagentcore_agent_runtime.universal](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_agent_runtime) | resource |
| [aws_bedrockagentcore_agent_runtime_endpoint.previous](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_agent_runtime_endpoint) | resource |
| [aws_bedrockagentcore_agent_runtime_endpoint.stable](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_agent_runtime_endpoint) | resource |
| [aws_bedrockagentcore_resource_policy.invoke](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_resource_policy) | resource |
| [aws_cloudwatch_log_resource_policy.transaction_search](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_resource_policy) | resource |
| [aws_iam_policy.agent_exec_boundary](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_policy.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_role.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.memory_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.memory_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.artifacts](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_ownership_controls.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_ownership_controls) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_xray_indexing_rule.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/xray_indexing_rule) | resource |
| [aws_xray_trace_segment_destination.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/xray_trace_segment_destination) | resource |
| [terraform_data.checks](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_default_tags.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/default_tags) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_agent_image_registry_account_id"></a> [agent\_image\_registry\_account\_id](#input\_agent\_image\_registry\_account\_id) | DataHub's image registry account. The agent boundary lets execution roles pull its data-agents/* images in this region. Change it only when DataHub asks; empty allows no cross-account pulls and needs base\_image\_uri unset. | `string` | `"795586375822"` | no |
| <a name="input_base_image_uri"></a> [base\_image\_uri](#input\_base\_image\_uri) | DataHub's base image for the universal runtime, by digest (<registry>.dkr.ecr.<region>.amazonaws.com/data-agents/universal@sha256:<digest>), as shown on DataHub's account linking page. Used only when the runtime is created: afterwards DataHub rolls the image through the deployer role. Change it only when DataHub asks, because an update with an older digest rolls the runtime back. Leave null to install the foundation without the runtime (for example, before DataHub's image is available); setting it later creates the runtime, and unsetting it again deletes the runtime. | `string` | `null` | no |
| <a name="input_datahub_manager_role_arn"></a> [datahub\_manager\_role\_arn](#input\_datahub\_manager\_role\_arn) | ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with external\_id) and invoke the universal runtime's stable and previous endpoints. | `string` | n/a | yes |
| <a name="input_enable_transaction_search"></a> [enable\_transaction\_search](#input\_enable\_transaction\_search) | Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it. | `bool` | `false` | no |
| <a name="input_external_id"></a> [external\_id](#input\_external\_id) | External ID DataHub presents when it assumes the deployer role, as shown on DataHub's account linking page. It identifies this account link (confused-deputy protection); it is not a secret and is visible in the role's trust policy. | `string` | n/a | yes |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Prefix for everything the module creates. The runtime is named "<prefix>\_universal"; IAM names and paths start with "/<prefix>/<region>/". A second install in the same account and region needs another prefix. | `string` | `"dpa"` | no |
| <a name="input_network_mode"></a> [network\_mode](#input\_network\_mode) | Network mode of the universal runtime: PUBLIC, or VPC with vpc\_config. This release supports PUBLIC only. | `string` | `"PUBLIC"` | no |
| <a name="input_noncurrent_artifact_retention_days"></a> [noncurrent\_artifact\_retention\_days](#input\_noncurrent\_artifact\_retention\_days) | Days to keep superseded object versions in the artifact bucket. | `number` | `365` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to install into. Defaults to the provider's region. Install once per region; several regions can share one name\_prefix. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for every resource the module creates. Characters AWS rejects in IAM tags (anything but letters, digits, spaces and \_ . : / = + - @) are dropped, here and in the provider's default tags. | `map(string)` | `{}` | no |
| <a name="input_tenant_id"></a> [tenant\_id](#input\_tenant\_id) | DataHub tenant this account serves, as shown on DataHub's account linking page. DataHub may invoke the universal runtime only from a session tagged with this tenant. | `string` | n/a | yes |
| <a name="input_timeouts"></a> [timeouts](#input\_timeouts) | Create, update and delete timeouts for the universal runtime and its endpoints. A V2 runtime takes a few minutes to become ready; AgentCore's deletes may take much longer. | <pre>object({<br/>    create = optional(string, "60m")<br/>    update = optional(string, "60m")<br/>    delete = optional(string, "130m")<br/>  })</pre> | `{}` | no |
| <a name="input_transaction_search_indexing_percentage"></a> [transaction\_search\_indexing\_percentage](#input\_transaction\_search\_indexing\_percentage) | Percentage of spans Transaction Search indexes, when enable\_transaction\_search is true. | `number` | `1` | no |
| <a name="input_vpc_config"></a> [vpc\_config](#input\_vpc\_config) | Subnets and security groups for the universal runtime when network\_mode is VPC. The subnets need a route to the AWS APIs AgentCore uses (Bedrock, ECR, CloudWatch Logs, STS) and to your DataHub instance. | <pre>object({<br/>    subnet_ids         = list(string)<br/>    security_group_ids = list(string)<br/>  })</pre> | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_agent_exec_boundary_arn"></a> [agent\_exec\_boundary\_arn](#output\_agent\_exec\_boundary\_arn) | ARN of the agent permissions boundary that caps the universal runtime's execution role. Not meant for run-as roles: it allows no access to your data. |
| <a name="output_artifact_bucket_name"></a> [artifact\_bucket\_name](#output\_artifact\_bucket\_name) | Name of the versioned agent artifact bucket. |
| <a name="output_deployer_role_arn"></a> [deployer\_role\_arn](#output\_deployer\_role\_arn) | ARN of the deployer role DataHub assumes (with external\_id) to roll the universal runtime's image. Paste it into DataHub's account linking page. |
| <a name="output_foundation_version"></a> [foundation\_version](#output\_foundation\_version) | Version of the installed foundation, the same as the quick-create template's (template.yaml). Also the deployer role's dpa:foundation-version tag. |
| <a name="output_memory_exec_role_arn"></a> [memory\_exec\_role\_arn](#output\_memory\_exec\_role\_arn) | ARN of the shared AgentCore Memory execution role. |
| <a name="output_previous_endpoint_arn"></a> [previous\_endpoint\_arn](#output\_previous\_endpoint\_arn) | ARN of the runtime's previous endpoint, kept on the last good version for rollback. Null without base\_image\_uri. |
| <a name="output_published_template_url"></a> [published\_template\_url](#output\_published\_template\_url) | URL where DataHub publishes the same foundation as a CloudFormation template, for the quick-create link. |
| <a name="output_runtime_arn"></a> [runtime\_arn](#output\_runtime\_arn) | ARN of the universal AgentCore runtime (<name\_prefix>\_universal) that runs every DataHub agent. Null without base\_image\_uri. |
| <a name="output_runtime_id"></a> [runtime\_id](#output\_runtime\_id) | ID of the universal AgentCore runtime. Null without base\_image\_uri. |
| <a name="output_stable_endpoint_arn"></a> [stable\_endpoint\_arn](#output\_stable\_endpoint\_arn) | ARN of the runtime's stable endpoint, which DataHub invokes. Null without base\_image\_uri. |
| <a name="output_state_bucket_name"></a> [state\_bucket\_name](#output\_state\_bucket\_name) | Name of the bucket for the per-agent stacks' Terraform state. |
| <a name="output_template_version"></a> [template\_version](#output\_template\_version) | Version of the foundation in this module release. Kept for compatibility; the same as foundation\_version. |
| <a name="output_universal_exec_role_arn"></a> [universal\_exec\_role\_arn](#output\_universal\_exec\_role\_arn) | ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it. The role exists only with base\_image\_uri set. |
<!-- END_TF_DOCS -->
