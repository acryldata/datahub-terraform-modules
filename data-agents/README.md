# data-agents

Installs the DataHub Data Agents foundation in your AWS account: one Amazon Bedrock AgentCore runtime that runs every DataHub agent you enable, and the narrow roles DataHub needs to run it. Install it once per account and region.

This is the Terraform alternative to the CloudFormation quick-create link on DataHub's account linking page. Both install the same stack.

## What it installs

The module creates one CloudFormation stack (`<name_prefix>-agentcore-foundation`) from the foundation template in this directory, [template.yaml](template.yaml). `<p>` is `name_prefix` (default `dpa`) and `<r>` is the region.

- **Universal runtime** `<p>_universal`: an AgentCore runtime (platform V2, ARM64, `PUBLIC` network, HTTP) running DataHub's `data-agents/universal` image by digest. It runs every DataHub agent; DataHub picks the agent for each session.
- **Endpoints** `stable` and `previous`. DataHub always invokes `stable`; `previous` keeps the last good version warm for an instant rollback.
- **Execution role** `<p>-<r>-universal-exec`, under the agent boundary. It may pull `data-agents/*` images from DataHub's registry, write its own logs, traces and metrics, invoke Bedrock models, and assume [run-as roles](modules/run-as-role) under `/<p>/<r>/run-as/`.
- **Agent boundary** `<p>-<r>-agent-exec-boundary`: the most any agent execution role can ever do, whatever its own policy says.
- **Deployer role** `<p>-<r>-deployer`, trusting DataHub's manager role with your `external_id`. See below for exactly what it can do.
- **Invoke resource policies** on the runtime and both endpoints: DataHub's manager role may invoke and stop sessions, only from a session tagged with your `tenant_id`. The `DEFAULT` endpoint has no policy.
- Supporting resources the template also creates: two private, versioned S3 buckets, the shared memory execution role, and (only if `enable_transaction_search`) the account's X-Ray Transaction Search setting.

### What DataHub can and cannot do in your account

With the deployer role, DataHub can **only**:

- read and update the `<p>_universal` runtime and its endpoints, which is how it rolls the runtime to a new DataHub-published image and moves `stable`/`previous`;
- pass the universal execution role to AgentCore;
- read the deployer role itself (to see the installed foundation version).

Everything else is explicitly denied, including creating or deleting runtimes, endpoints or IAM roles, changing resource policies, listing other runtimes, and invoking.

With the invoke resource policies, DataHub's manager role can invoke and stop sessions on `stable` and `previous` of this runtime only, for your tenant only.

Every image roll is an `UpdateAgentRuntime` call in your CloudTrail. The runtime's execution role can only pull from DataHub's `data-agents/*` repositories, so the image DataHub sets is always one DataHub published.

## Design: wrapping the CloudFormation template

The module installs the CloudFormation template in this directory, [template.yaml](template.yaml), with `aws_cloudformation_stack` and `template_body`, instead of declaring each resource natively:

- **One source of truth.** DataHub publishes this same file, unchanged, as `v<N>/template.yaml` for the CloudFormation quick-create link (the `published_template_url` output). Terraform and quick-create customers get the identical stack, and DataHub verifies one shape when you link the account.
- **Pinned by the module release.** The template is part of the module, so the `ref` you pin decides the template version. Upgrading is a `ref` bump whose template diff you can read in the release.
- **Nothing blocked by wrapping.** The AgentCore runtime, endpoints and resource policies are CloudFormation resource types, and every output DataHub needs is a stack output or a fixed name.

The trade-off: `terraform plan` shows the whole template as one changed `template_body`, not each IAM statement as a resource. Read the `template.yaml` diff between releases before you bump the `ref`.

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

The identity applying the module needs CloudFormation permissions plus permission to create everything above (IAM roles and managed policies with names, S3 buckets, AgentCore runtimes, endpoints and resource policies). Pass `cloudformation_role_arn` to have CloudFormation use a service role instead.

### Installing before the runtime

`base_image_uri` may be left unset. The stack then installs everything except the universal runtime, its execution role, endpoints and invoke policies, and the runtime outputs are null. Set `base_image_uri` later to create the runtime with a stack update. Unsetting it again deletes the runtime.

### Run-as roles

Most agents need no AWS identity of their own. For one that does (for example, to read one of your S3 buckets), create a run-as role with [modules/run-as-role](modules/run-as-role) and set it on the agent in DataHub. Only that agent's sessions can assume it. The agent's Bedrock model calls run as that role too, so the submodule also grants model access by default (`bedrock_model_access`).

### Network mode

Template version 2 creates a `PUBLIC` runtime only. `network_mode = "VPC"` with `vpc_config` is accepted by the module, but fails at plan until a release whose template supports VPC networking.

### Several regions or tenants

- **Another region:** DataHub's base image is available in `us-west-2` only for now, and the runtime pulls it from its own region. Ask DataHub before installing in another region. Once the image is available there, apply the module again with a provider (or `region`) for that region and the `base_image_uri` DataHub gives you for it. Names include the region, so the same `name_prefix` works.
- **Another tenant in the same account and region:** apply it again with another `name_prefix`. Each stack has one `external_id` and one `tenant_id`.

## Upgrading

When DataHub announces a new foundation version, bump the module `ref` to the release that carries it and apply. CloudFormation updates the stack in place.

Leave `base_image_uri` alone unless DataHub asks you to change it. DataHub rolls the runtime's image after install; a stack update with an older digest rolls the runtime back.

## Tags

`tags` and the AWS provider's `default_tags` go on the stack, and CloudFormation copies them to the resources it creates. CloudFormation allows fewer characters in stack tags than AWS allows in resource tags: only letters, digits, spaces and `_ . : / = + - @`. A comma, parentheses or `&` would fail `CreateStack`, so the module drops those characters from tag keys and values; for example, `runtime, deployer` becomes `runtime deployer`. The cleaned-up value overrides the provider's default tag on the stack.

## Uninstalling

`terraform destroy` deletes the stack. The two S3 buckets and the agent boundary are retained on purpose. Delete them by hand before installing again with the same `name_prefix` in the same account and region.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3 |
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
| [aws_cloudformation_stack.foundation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudformation_stack) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_default_tags.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/default_tags) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_agent_image_registry_account_id"></a> [agent\_image\_registry\_account\_id](#input\_agent\_image\_registry\_account\_id) | DataHub's image registry account. Leave null to use the template's default; change it only when DataHub asks. | `string` | `null` | no |
| <a name="input_base_image_uri"></a> [base\_image\_uri](#input\_base\_image\_uri) | DataHub's base image for the universal runtime, by digest (<registry>.dkr.ecr.<region>.amazonaws.com/data-agents/universal@sha256:<digest>), as shown on DataHub's account linking page. Used only when the runtime is created: afterwards DataHub rolls the image through the deployer role. Change it only when DataHub asks, because an update with an older digest rolls the runtime back. Leave null to install the foundation without the runtime (for example, before DataHub's image is available); setting it later creates the runtime, and unsetting it again deletes the runtime. | `string` | `null` | no |
| <a name="input_cloudformation_role_arn"></a> [cloudformation\_role\_arn](#input\_cloudformation\_role\_arn) | Optional IAM role CloudFormation uses to create the stack's resources. Leave null to use the caller's credentials. | `string` | `null` | no |
| <a name="input_datahub_manager_role_arn"></a> [datahub\_manager\_role\_arn](#input\_datahub\_manager\_role\_arn) | ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with external\_id) and invoke the universal runtime's stable and previous endpoints. | `string` | n/a | yes |
| <a name="input_enable_transaction_search"></a> [enable\_transaction\_search](#input\_enable\_transaction\_search) | Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it. | `bool` | `false` | no |
| <a name="input_external_id"></a> [external\_id](#input\_external\_id) | External ID DataHub presents when it assumes the deployer role, as shown on DataHub's account linking page. It identifies this account link (confused-deputy protection); it is not a secret and is visible in the role's trust policy. | `string` | n/a | yes |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Prefix for everything the stack creates. The runtime is named "<prefix>\_universal"; IAM names and paths start with "/<prefix>/<region>/". A second install in the same account and region needs another prefix. | `string` | `"dpa"` | no |
| <a name="input_network_mode"></a> [network\_mode](#input\_network\_mode) | Network mode of the universal runtime: PUBLIC, or VPC with vpc\_config. The foundation template in this release supports PUBLIC only. | `string` | `"PUBLIC"` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to install into. Defaults to the provider's region. Install once per region; several regions can share one name\_prefix. | `string` | `null` | no |
| <a name="input_stack_name"></a> [stack\_name](#input\_stack\_name) | Name of the CloudFormation stack. Defaults to "<name\_prefix>-agentcore-foundation". | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for the stack. CloudFormation propagates them to the resources it creates. Characters CloudFormation rejects in stack tags (anything but letters, digits, spaces and \_ . : / = + - @) are dropped, here and in the provider's default tags. | `map(string)` | `{}` | no |
| <a name="input_tenant_id"></a> [tenant\_id](#input\_tenant\_id) | DataHub tenant this account serves, as shown on DataHub's account linking page. DataHub may invoke the universal runtime only from a session tagged with this tenant. | `string` | n/a | yes |
| <a name="input_timeouts"></a> [timeouts](#input\_timeouts) | Create, update and delete timeouts for the stack. Creating the runtime and its endpoints takes about 10 minutes; AgentCore's delete handlers may take much longer. | <pre>object({<br/>    create = optional(string, "60m")<br/>    update = optional(string, "60m")<br/>    delete = optional(string, "130m")<br/>  })</pre> | `{}` | no |
| <a name="input_vpc_config"></a> [vpc\_config](#input\_vpc\_config) | Subnets and security groups for the universal runtime when network\_mode is VPC. The subnets need a route to the AWS APIs AgentCore uses (Bedrock, ECR, CloudWatch Logs, STS) and to your DataHub instance. | <pre>object({<br/>    subnet_ids         = list(string)<br/>    security_group_ids = list(string)<br/>  })</pre> | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_agent_exec_boundary_arn"></a> [agent\_exec\_boundary\_arn](#output\_agent\_exec\_boundary\_arn) | ARN of the agent permissions boundary that caps the universal runtime's execution role. Not meant for run-as roles: it allows no access to your data. |
| <a name="output_deployer_role_arn"></a> [deployer\_role\_arn](#output\_deployer\_role\_arn) | ARN of the deployer role DataHub assumes (with external\_id) to roll the universal runtime's image. Paste it into DataHub's account linking page. |
| <a name="output_foundation_version"></a> [foundation\_version](#output\_foundation\_version) | Version of the installed foundation template. |
| <a name="output_previous_endpoint_arn"></a> [previous\_endpoint\_arn](#output\_previous\_endpoint\_arn) | ARN of the runtime's previous endpoint, kept on the last good version for rollback. Null without base\_image\_uri. |
| <a name="output_published_template_url"></a> [published\_template\_url](#output\_published\_template\_url) | URL where DataHub publishes the same template for the CloudFormation quick-create link. |
| <a name="output_runtime_arn"></a> [runtime\_arn](#output\_runtime\_arn) | ARN of the universal AgentCore runtime (<name\_prefix>\_universal) that runs every DataHub agent. Null without base\_image\_uri. |
| <a name="output_runtime_id"></a> [runtime\_id](#output\_runtime\_id) | ID of the universal AgentCore runtime. Null without base\_image\_uri. |
| <a name="output_stable_endpoint_arn"></a> [stable\_endpoint\_arn](#output\_stable\_endpoint\_arn) | ARN of the runtime's stable endpoint, which DataHub invokes. Null without base\_image\_uri. |
| <a name="output_stack_id"></a> [stack\_id](#output\_stack\_id) | ID of the CloudFormation stack. |
| <a name="output_template_version"></a> [template\_version](#output\_template\_version) | Version of the foundation template in this module release (template.yaml). Known at plan, unlike foundation\_version. |
| <a name="output_universal_exec_role_arn"></a> [universal\_exec\_role\_arn](#output\_universal\_exec\_role\_arn) | ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it. The role exists only with base\_image\_uri set. |
<!-- END_TF_DOCS -->
