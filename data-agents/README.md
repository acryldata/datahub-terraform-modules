# data-agents

Installs the DataHub Data Agents foundation in your AWS account: one Amazon Bedrock AgentCore runtime that runs every DataHub agent you enable, and the narrow roles DataHub needs to run it. Install it once per account and region.

## What it installs

`<p>` is `name_prefix` (default `dpa`) and `<r>` is the region.

- **Universal runtime** `<p>_universal`: an AgentCore runtime (platform V2, ARM64, `PUBLIC` network, HTTP) running DataHub's `data-agents/universal` image by digest. It runs every DataHub agent; DataHub picks the agent for each session.
- **Endpoints** `stable` and `previous`. DataHub always invokes `stable`; `previous` keeps the last good version warm for an instant rollback.
- **Execution role** `<p>-<r>-universal-exec`, under the agent boundary. It may pull the `data-agents/universal` image from DataHub's registry, write its own logs, traces and metrics, invoke Bedrock models, and assume [run-as roles](modules/run-as-role) under `/<p>/<r>/run-as/`.
- **Agent boundary** `<p>-<r>-agent-exec-boundary`: the most the execution role can ever do, whatever its own policy says.
- **Deployer role** `<p>-<r>-deployer` and its policy `<p>-<r>-agent-deployer`, trusting DataHub's manager role with each tenant's own external id (see [Tenants](#tenants)). See below for exactly what it can do.
- **Invoke resource policies** on the runtime and both endpoints: DataHub's manager role may invoke and stop sessions, only from a session tagged with one of your `tenants`. The `DEFAULT` endpoint has no policy, and with no tenants there are no invoke policies at all.
- **Transaction Search** (only if `enable_transaction_search`): the account's X-Ray Transaction Search setting.

Terraform creates the endpoints only after the runtime's first version is ready, so no extra resource is needed for that ordering.

### What DataHub can and cannot do in your account

With the deployer role, DataHub can **only**:

- read and update the `<p>_universal` runtime and its endpoints, which is how it rolls the runtime to a new DataHub-published image and moves `stable`/`previous`;
- pass the universal execution role to AgentCore;
- read the deployer role itself (to see the installed foundation version).

Everything else is explicitly denied, including creating or deleting runtimes, endpoints or IAM roles, changing resource policies, listing other runtimes, and invoking.

With the invoke resource policies, DataHub's manager role can invoke and stop sessions on `stable` and `previous` of this runtime only, for the tenants you listed only.

`UpdateAgentRuntime` has no IAM condition keys, so the deployer could also change the runtime's other settings (its network, lifecycle or inbound authorizer), not just its image. DataHub changes only the image. Every such call is in your CloudTrail.

Every image roll is an `UpdateAgentRuntime` call in your CloudTrail. The runtime's execution role can only pull DataHub's `data-agents/universal` repository, so the image DataHub sets is always one DataHub published. The module ignores later changes to the runtime's image and the endpoints' versions, so a `terraform apply` never undoes a roll.

## Usage

Copy the values from DataHub's account linking page:

```hcl
module "data_agents" {
  source = "github.com/acryldata/datahub-terraform-modules//data-agents?ref=<tag>"

  datahub_manager_role_arn = "<from DataHub>"
  base_image_uri           = "<from DataHub>"
  tenants = {
    "<tenant id from DataHub>" = "<external id from DataHub>"
  }
}
```

Then paste the outputs `deployer_role_arn`, `runtime_arn`, `stable_endpoint_arn`, `previous_endpoint_arn` and `foundation_version` into the account linking page. See [example/](example) for a full configuration, including a run-as role.

The identity applying the module needs permission to create everything above: IAM roles and managed policies with names, AgentCore runtimes, endpoints and resource policies, and (for Transaction Search) CloudWatch Logs resource policies and X-Ray settings.

### Tenants

`tenants` maps each DataHub tenant this install serves to the external id DataHub issued for its link to this account and region. Both are on DataHub's account linking page.

- **Isolation.** The deployer role's trust has one statement per tenant, pairing that tenant's external id with its `tenant` session tag. A DataHub session for one tenant can't assume the role with another tenant's external id. The invoke policies allow only sessions tagged with a listed tenant.
- **Adding or removing a tenant** updates the deployer role's trust and the three invoke policies in place. Nothing is replaced, and the other tenants' links keep working.
- **What tenants share.** Every listed tenant's agents run in the one universal runtime, under its one execution role. A [run-as role](modules/run-as-role) trusts an agent by its key, not by tenant, so an agent's run-as role is open to that agent in every listed tenant. List only tenants that may share that access, for example several DataHub tenants of one company. DataHub rolls the runtime's image from each tenant's link, so ask DataHub before listing a second tenant.
- **No tenants.** `tenants` may be empty. The foundation is installed, but nobody can assume the deployer role or invoke the runtime until you add a tenant.
- **How many.** Each tenant adds about 330 characters to the deployer role's trust policy. IAM's default quota is 2048 characters, about five tenants; raise "Role trust policy length" in Service Quotas (at most 4096, about eleven tenants) for more. The module fails at plan past 4096.
- **`tenant_id` and `external_id`** are the one-tenant form from earlier releases. They still work and render exactly what they did, so an existing install plans with no changes. Moving the tenant into `tenants` changes nothing either. Don't list one tenant in both.

### Installing before the runtime

`base_image_uri` may be left unset. The module then installs everything except the universal runtime, its execution role and boundary, endpoints and invoke policies, and the runtime outputs are null. Set `base_image_uri` later to create them. Unsetting it again deletes them.

### Run-as roles

Most agents need no AWS identity of their own. For one that does (for example, to read one of your S3 buckets), create a run-as role with [modules/run-as-role](modules/run-as-role) and set it on the agent in DataHub. Only that agent's sessions can assume it. The agent's Bedrock model calls run as that role too, so the submodule also grants model access by default (`bedrock_model_access`).

### Network mode

This release creates a `PUBLIC` runtime only. `network_mode = "VPC"` with `vpc_config` is accepted, but fails at plan until a release that supports VPC networking.

### Several regions or tenants

- **Another region:** DataHub's base image is available in `us-west-2` only for now, and the runtime pulls it from its own region. Ask DataHub before installing in another region. Once the image is available there, apply the module again with a provider (or `region`) for that region and the `base_image_uri` DataHub gives you for it. Names include the region, so the same `name_prefix` works.
- **Another tenant in the same account and region:** add it to `tenants` and apply (see [Tenants](#tenants) for what tenants share). One install serves every tenant in the account and region; don't install it again.

## Upgrading

When DataHub announces a new foundation version, bump the module `ref` to the release that carries it and apply. Read the plan: each resource change shows as its own diff.

DataHub rolls the runtime's image after install, so the module ignores `base_image_uri` once the runtime exists: changing it neither rolls the runtime forward nor back. It only matters when the runtime is created.

Foundation version 4 adds `catalog_trust`. Leave it at its default, `"prod"`, which changes nothing on the runtime.

This release adds `tenants`, so one install can serve several DataHub tenants. `tenant_id` and `external_id` still work and plan with no changes. To serve another tenant, move to `tenants` and add it (see [Tenants](#tenants)).

## Tags

`tags` and the AWS provider's `default_tags` go on every resource. IAM accepts only letters, digits, spaces and `_ . : / = + - @` in tag keys and values, so a comma, parentheses or `&` in either fails: in `tags`, at plan; in `default_tags`, at apply.

## Uninstalling

`terraform destroy` deletes what the module created. Two things stay:

- **The runtime's log groups** (`/aws/bedrock-agentcore/runtimes/<p>_universal-*`), which AgentCore creates. Delete them yourself.
- **Transaction Search**, if it was on. The provider can't undo the X-Ray settings, so destroying the module (or setting `enable_transaction_search = false`) only removes the log resource policy, and X-Ray keeps sending spans to CloudWatch Logs without permission to write them. Turn it back off first, unless something else in the account uses it: `aws xray update-trace-segment-destination --destination XRay`.

## Tests

`terraform init -backend=false && terraform test` runs [tests/plan.tftest.hcl](tests/plan.tftest.hcl) against a mocked AWS provider (no AWS access needed): with and without `base_image_uri`, that the boundary allows exactly the execution role's actions, that `tenant_id`/`external_id` render the deployer trust exactly as before, one trust statement per tenant in `tenants` and none with no tenants, and the rejection of `VPC`, a bad tag, a base image outside DataHub's registry in the install region, a shared external id, a tenant in both forms, and too many tenants for the trust policy.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.4 |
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
| [aws_iam_role.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_xray_indexing_rule.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/xray_indexing_rule) | resource |
| [aws_xray_trace_segment_destination.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/xray_trace_segment_destination) | resource |
| [terraform_data.checks](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_agent_image_registry_account_id"></a> [agent\_image\_registry\_account\_id](#input\_agent\_image\_registry\_account\_id) | DataHub's image registry account. The execution role and its boundary may pull its data-agents/universal image in this region. Change it only when DataHub asks; empty allows no cross-account pulls and needs base\_image\_uri unset. | `string` | `"795586375822"` | no |
| <a name="input_base_image_uri"></a> [base\_image\_uri](#input\_base\_image\_uri) | DataHub's base image for the universal runtime, by digest (<registry>.dkr.ecr.<region>.amazonaws.com/data-agents/universal@sha256:<digest>), as shown on DataHub's account linking page. Used only when the runtime is created: afterwards DataHub rolls the image through the deployer role, and the module ignores changes to this value (it never rolls the image back or forward). Leave null to install the foundation without the runtime (for example, before DataHub's image is available); setting it later creates the runtime, and unsetting it again deletes the runtime. | `string` | `null` | no |
| <a name="input_catalog_trust"></a> [catalog\_trust](#input\_catalog\_trust) | Which catalog signing keys the universal runtime trusts (UNIVERSAL\_AGENT\_CATALOG\_TRUST). Leave "prod": "staging" is for DataHub's own staging accounts, whose runtimes DataHub rolls onto its staging base image. | `string` | `"prod"` | no |
| <a name="input_datahub_manager_role_arn"></a> [datahub\_manager\_role\_arn](#input\_datahub\_manager\_role\_arn) | ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with a tenant's external id) and invoke the universal runtime's stable and previous endpoints. | `string` | n/a | yes |
| <a name="input_enable_transaction_search"></a> [enable\_transaction\_search](#input\_enable\_transaction\_search) | Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it. Turning it off again doesn't reset X-Ray; see the README's Uninstalling section. | `bool` | `false` | no |
| <a name="input_external_id"></a> [external\_id](#input\_external\_id) | Deprecated: use tenants. External ID of the one tenant this install serves, with tenant\_id. Kept so installs from before tenants plan with no changes. | `string` | `null` | no |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Prefix for everything the module creates. The runtime is named "<prefix>\_universal"; IAM names and paths start with "/<prefix>/<region>/". Install once per account and region: one install serves every tenant in tenants. | `string` | `"dpa"` | no |
| <a name="input_network_mode"></a> [network\_mode](#input\_network\_mode) | Network mode of the universal runtime: PUBLIC, or VPC with vpc\_config. This release supports PUBLIC only. | `string` | `"PUBLIC"` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to install into. Defaults to the provider's region. Install once per region; several regions can share one name\_prefix. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for every resource the module creates, on top of the provider's default\_tags. IAM accepts only letters, digits, spaces and \_ . : / = + - @ in tag keys and values. | `map(string)` | `{}` | no |
| <a name="input_tenant_id"></a> [tenant\_id](#input\_tenant\_id) | Deprecated: use tenants. DataHub tenant this install serves, with external\_id. Kept so installs from before tenants plan with no changes. | `string` | `null` | no |
| <a name="input_tenants"></a> [tenants](#input\_tenants) | DataHub tenants this install serves: tenant id => external id, both as shown on DataHub's account linking page. Each tenant's DataHub may assume the deployer role only with its own external id, and invoke the universal runtime only from a session tagged with its own tenant. Adding or removing a tenant updates the deployer role's trust and the invoke policies in place. May be empty: the foundation is then installed, but DataHub can neither assume the deployer role nor invoke the runtime until a tenant is added. | `map(string)` | `{}` | no |
| <a name="input_timeouts"></a> [timeouts](#input\_timeouts) | Create, update and delete timeouts for the universal runtime and its endpoints. A V2 runtime takes a few minutes to become ready; AgentCore's deletes may take much longer. | <pre>object({<br/>    create = optional(string, "60m")<br/>    update = optional(string, "60m")<br/>    delete = optional(string, "130m")<br/>  })</pre> | `{}` | no |
| <a name="input_transaction_search_indexing_percentage"></a> [transaction\_search\_indexing\_percentage](#input\_transaction\_search\_indexing\_percentage) | Percentage of spans Transaction Search indexes, when enable\_transaction\_search is true. | `number` | `1` | no |
| <a name="input_vpc_config"></a> [vpc\_config](#input\_vpc\_config) | Subnets and security groups for the universal runtime when network\_mode is VPC. The subnets need a route to the AWS APIs AgentCore uses (Bedrock, ECR, CloudWatch Logs, STS) and to your DataHub instance. | <pre>object({<br/>    subnet_ids         = list(string)<br/>    security_group_ids = list(string)<br/>  })</pre> | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_agent_exec_boundary_arn"></a> [agent\_exec\_boundary\_arn](#output\_agent\_exec\_boundary\_arn) | ARN of the permissions boundary that caps the universal runtime's execution role. Not meant for run-as roles: it allows no access to your data. Null without base\_image\_uri. |
| <a name="output_deployer_role_arn"></a> [deployer\_role\_arn](#output\_deployer\_role\_arn) | ARN of the deployer role DataHub assumes (with external\_id) to roll the universal runtime's image. Paste it into DataHub's account linking page. |
| <a name="output_foundation_version"></a> [foundation\_version](#output\_foundation\_version) | Version of the installed foundation. Also the deployer role's dpa:foundation-version tag. |
| <a name="output_previous_endpoint_arn"></a> [previous\_endpoint\_arn](#output\_previous\_endpoint\_arn) | ARN of the runtime's previous endpoint, kept on the last good version for rollback. Null without base\_image\_uri. |
| <a name="output_runtime_arn"></a> [runtime\_arn](#output\_runtime\_arn) | ARN of the universal AgentCore runtime (<name\_prefix>\_universal) that runs every DataHub agent. Null without base\_image\_uri. |
| <a name="output_runtime_id"></a> [runtime\_id](#output\_runtime\_id) | ID of the universal AgentCore runtime. Null without base\_image\_uri. |
| <a name="output_stable_endpoint_arn"></a> [stable\_endpoint\_arn](#output\_stable\_endpoint\_arn) | ARN of the runtime's stable endpoint, which DataHub invokes. Null without base\_image\_uri. |
| <a name="output_universal_exec_role_arn"></a> [universal\_exec\_role\_arn](#output\_universal\_exec\_role\_arn) | ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it. Null without base\_image\_uri, since the role doesn't exist then. |
<!-- END_TF_DOCS -->
