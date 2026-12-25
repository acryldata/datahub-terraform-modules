# data-agents

Installs the DataHub Data Agents foundation in your AWS account: one Amazon Bedrock AgentCore runtime that runs every DataHub agent you enable, and the narrow roles DataHub needs to run it. Install it once per account and region.

## What it installs

`<p>` is `name_prefix` (default `dpa`) and `<r>` is the region.

- **Universal runtime** `<p>_universal`: an AgentCore runtime (platform V2, ARM64, `PUBLIC` network, HTTP) running DataHub's `data-agents/universal` image by digest. It runs every DataHub agent; DataHub picks the agent for each session.
- **Endpoints** `stable` and `previous`. DataHub always invokes `stable`; `previous` keeps the last good version warm for an instant rollback.
- **Execution role** `<p>-<r>-universal-exec`, under the agent boundary. It may pull the `data-agents/universal` image from DataHub's registry, write its own logs, traces and metrics, invoke Bedrock models, and assume [run-as roles](modules/run-as-role) under `/<p>/<r>/run-as/`.
- **Agent boundary** `<p>-<r>-agent-exec-boundary`: the most the execution role can ever do, whatever its own policy says.
- **Deployer role** `<p>-<r>-deployer` and its policy `<p>-<r>-agent-deployer`, trusting DataHub's manager role with your `external_id`. See below for exactly what it can do.
- **Invoke resource policies** on the runtime and both endpoints: DataHub's manager role may invoke and stop sessions, only from a session tagged with your `tenant_id`. The `DEFAULT` endpoint has no policy.
- **Transaction Search** (only if `enable_transaction_search`): the account's X-Ray Transaction Search setting.
- **Sandbox** (only if `enable_sandbox`): a locked VPC and one AgentCore Code Interpreter `<p>_sandbox` in it, where agents run code. See [Sandbox](#sandbox).

Terraform creates the endpoints only after the runtime's first version is ready, so no extra resource is needed for that ordering.

### What DataHub can and cannot do in your account

With the deployer role, DataHub can **only**:

- read and update the `<p>_universal` runtime and its endpoints, which is how it rolls the runtime to a new DataHub-published image and moves `stable`/`previous`;
- pass the universal execution role to AgentCore;
- read the deployer role itself (to see the installed foundation version).

Everything else is explicitly denied, including creating or deleting runtimes, endpoints or IAM roles, changing resource policies, listing other runtimes, and invoking.

With the invoke resource policies, DataHub's manager role can invoke and stop sessions on `stable` and `previous` of this runtime only, for your tenant only.

`UpdateAgentRuntime` has no IAM condition keys, so the deployer could also change the runtime's other settings (its network, lifecycle or inbound authorizer), not just its image. DataHub changes only the image. Every such call is in your CloudTrail.

Every image roll is an `UpdateAgentRuntime` call in your CloudTrail. The runtime's execution role can only pull DataHub's `data-agents/universal` repository, so the image DataHub sets is always one DataHub published. The module ignores later changes to the runtime's image and the endpoints' versions, so a `terraform apply` never undoes a roll.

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

The identity applying the module needs permission to create everything above: IAM roles and managed policies with names, AgentCore runtimes, endpoints and resource policies, (for Transaction Search) CloudWatch Logs resource policies and X-Ray settings, and (for the sandbox) a VPC, subnets, security groups and an AgentCore Code Interpreter.

### Installing before the runtime

`base_image_uri` may be left unset. The module then installs everything except the universal runtime, its execution role and boundary, endpoints and invoke policies, and the runtime outputs are null. Set `base_image_uri` later to create them. Unsetting it again deletes them.

### Run-as roles

Most agents need no AWS identity of their own. For one that does (for example, to read one of your S3 buckets), create a run-as role with [modules/run-as-role](modules/run-as-role) and set it on the agent in DataHub. Only that agent's sessions can assume it. The agent's Bedrock model calls run as that role too, so the submodule also grants model access by default (`bedrock_model_access`).

### Sandbox

Agents can run code (for example, Python over a query result) in a sandbox: one session of an AgentCore Code Interpreter, in its own microVM. It is off by default. `enable_sandbox = true` adds:

- **A locked VPC** `<p>-sandbox` (`sandbox_vpc_cidr`, default `10.255.0.0/24`): DNS support and DNS hostnames off, no IPv6, no internet or NAT gateway, no VPC endpoints, no peering, and a main route table with the local route only. It has no route in or out, so its CIDR may overlap your other networks.
- **Two private subnets**, one in each of two Availability Zones AgentCore supports (`sandbox_availability_zone_ids`, by default the region's first two [supported zones](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agentcore-vpc.html#agentcore-supported-azs)).
- **A security group** `<p>-sandbox` with no rules in either direction, for the interpreter's network interfaces. The VPC's default security group is stripped of its rules too, and nothing uses it.
- **The interpreter** `<p>_sandbox`: `VPC` network mode on those subnets and that security group, and **no execution role**, so code in a sandbox has no AWS credentials and no network.
- **One more statement** (`UseTheSandboxInterpreter`) in the execution role's policy and in the agent boundary: start, invoke, get and stop sessions on that interpreter's ARN only. The role can't list, create, delete or tag interpreters, and can't use any other one, AWS's managed interpreter included.
- **A tag** `dpa:sandbox-interpreter-id` on the deployer role, next to `dpa:universal-runtime-id`. DataHub reads it with the `iam:GetRole` it already has, so the deployer gets no new permission. Without the tag DataHub uses no sandbox.

It needs `base_image_uri`: the sandbox is for the universal runtime. Turning it on changes nothing else: the runtime, its endpoints and the deployer's permissions stay as they are.

The first VPC-mode AgentCore resource in an account makes AgentCore create its service-linked role `AWSServiceRoleForBedrockAgentCoreNetwork`, which it uses for the network interfaces in the subnets. If the role doesn't exist yet, the identity applying the module needs `iam:CreateServiceLinkedRole` for `network.bedrock-agentcore.amazonaws.com`. The module doesn't manage that role: it is one per account, shared with anything else that uses AgentCore in a VPC.

The VPC, subnets, security groups and the interpreter cost nothing by themselves. AgentCore bills each sandbox session for the CPU and memory it uses, by the second. The VPC counts against the account's VPCs-per-region quota (5 by default).

Replacing the interpreter (a change of its name, subnets or security group) gives it a new ID, and the tag and both policies follow in the same apply.

### Network mode

This release creates a `PUBLIC` runtime only. `network_mode = "VPC"` with `vpc_config` is accepted, but fails at plan until a release that supports VPC networking.

### Several regions or tenants

- **Another region:** DataHub's base image is available in `us-west-2` only for now, and the runtime pulls it from its own region. Ask DataHub before installing in another region. Once the image is available there, apply the module again with a provider (or `region`) for that region and the `base_image_uri` DataHub gives you for it. Names include the region, so the same `name_prefix` works.
- **Another tenant in the same account and region:** apply it again with another `name_prefix`. Each install has one `external_id` and one `tenant_id`.

## Upgrading

When DataHub announces a new foundation version, bump the module `ref` to the release that carries it and apply. Read the plan: each resource change shows as its own diff.

DataHub rolls the runtime's image after install, so the module ignores `base_image_uri` once the runtime exists: changing it neither rolls the runtime forward nor back. It only matters when the runtime is created.

Foundation version 4 adds `catalog_trust`. Leave it at its default, `"prod"`, which changes nothing on the runtime.

`enable_sandbox` is new and off by default: upgrading to a release that has it changes nothing until you set it.

## Tags

`tags` and the AWS provider's `default_tags` go on every resource. IAM accepts only letters, digits, spaces and `_ . : / = + - @` in tag keys and values, so a comma, parentheses or `&` in either fails: in `tags`, at plan; in `default_tags`, at apply.

## Uninstalling

`terraform destroy` deletes what the module created. A few things stay:

- **The runtime's log groups** (`/aws/bedrock-agentcore/runtimes/<p>_universal-*`), which AgentCore creates. Delete them yourself.
- **The sandbox's network interfaces**, for a while. AgentCore creates them in the sandbox subnets, and AWS can keep them attached for hours after the interpreter is deleted (more than four hours in our testing). Until AWS releases them, deleting the subnets and the security group fails, so a destroy (or setting `enable_sandbox = false`) deletes the interpreter and then stops there. Run it again once AWS has released them. Don't force-detach them.
- **Transaction Search**, if it was on. The provider can't undo the X-Ray settings, so destroying the module (or setting `enable_transaction_search = false`) only removes the log resource policy, and X-Ray keeps sending spans to CloudWatch Logs without permission to write them. Turn it back off first, unless something else in the account uses it: `aws xray update-trace-segment-destination --destination XRay`.

## Tests

`terraform init -backend=false && terraform test` runs [tests/plan.tftest.hcl](tests/plan.tftest.hcl) against a mocked AWS provider (no AWS access needed): with and without `base_image_uri`, that the boundary allows exactly the execution role's actions, the sandbox (off by default; when on, the locked VPC, the interpreter without a role, the same statement in the role's policy and the boundary, and the deployer tag), and the rejection of `VPC`, a bad tag, a sandbox without the runtime, and a base image outside DataHub's registry in the install region.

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
| [aws_bedrockagentcore_code_interpreter.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_code_interpreter) | resource |
| [aws_bedrockagentcore_resource_policy.invoke](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/bedrockagentcore_resource_policy) | resource |
| [aws_cloudwatch_log_resource_policy.transaction_search](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_resource_policy) | resource |
| [aws_default_route_table.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/default_route_table) | resource |
| [aws_default_security_group.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/default_security_group) | resource |
| [aws_iam_policy.agent_exec_boundary](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_policy.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_role.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.universal_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.deployer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_security_group.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_subnet.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/subnet) | resource |
| [aws_vpc.sandbox](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc) | resource |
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
| <a name="input_datahub_manager_role_arn"></a> [datahub\_manager\_role\_arn](#input\_datahub\_manager\_role\_arn) | ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with external\_id) and invoke the universal runtime's stable and previous endpoints. | `string` | n/a | yes |
| <a name="input_enable_sandbox"></a> [enable\_sandbox](#input\_enable\_sandbox) | Create the sandbox where agents run code: a locked VPC (no DNS, no gateways, endpoints or peering, a security group without rules) and one AgentCore Code Interpreter in it, with no execution role. The universal runtime's execution role may then start, use and stop sessions of that interpreter only. Needs base\_image\_uri. | `bool` | `false` | no |
| <a name="input_enable_transaction_search"></a> [enable\_transaction\_search](#input\_enable\_transaction\_search) | Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it. Turning it off again doesn't reset X-Ray; see the README's Uninstalling section. | `bool` | `false` | no |
| <a name="input_external_id"></a> [external\_id](#input\_external\_id) | External ID DataHub presents when it assumes the deployer role, as shown on DataHub's account linking page. It identifies this account link (confused-deputy protection); it is not a secret and is visible in the role's trust policy. | `string` | n/a | yes |
| <a name="input_name_prefix"></a> [name\_prefix](#input\_name\_prefix) | Prefix for everything the module creates. The runtime is named "<prefix>\_universal"; IAM names and paths start with "/<prefix>/<region>/". A second install in the same account and region needs another prefix. | `string` | `"dpa"` | no |
| <a name="input_network_mode"></a> [network\_mode](#input\_network\_mode) | Network mode of the universal runtime: PUBLIC, or VPC with vpc\_config. This release supports PUBLIC only. | `string` | `"PUBLIC"` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to install into. Defaults to the provider's region. Install once per region; several regions can share one name\_prefix. | `string` | `null` | no |
| <a name="input_sandbox_availability_zone_ids"></a> [sandbox\_availability\_zone\_ids](#input\_sandbox\_availability\_zone\_ids) | The two Availability Zone IDs (such as usw2-az1, not zone names) for the sandbox subnets, when enable\_sandbox is true. Leave null for the first two zones AgentCore supports in the region. Set it in a region the module doesn't know yet, or to choose other supported zones. | `list(string)` | `null` | no |
| <a name="input_sandbox_vpc_cidr"></a> [sandbox\_vpc\_cidr](#input\_sandbox\_vpc\_cidr) | IPv4 CIDR of the sandbox VPC, when enable\_sandbox is true. Split in half between its two subnets. The VPC has no route out or in, so it may overlap your other networks. | `string` | `"10.255.0.0/24"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for every resource the module creates, on top of the provider's default\_tags. IAM accepts only letters, digits, spaces and \_ . : / = + - @ in tag keys and values. | `map(string)` | `{}` | no |
| <a name="input_tenant_id"></a> [tenant\_id](#input\_tenant\_id) | DataHub tenant this account serves, as shown on DataHub's account linking page. DataHub may invoke the universal runtime only from a session tagged with this tenant. | `string` | n/a | yes |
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
| <a name="output_sandbox_code_interpreter_arn"></a> [sandbox\_code\_interpreter\_arn](#output\_sandbox\_code\_interpreter\_arn) | ARN of the sandbox's Code Interpreter, the only one the universal runtime's execution role may use. Null without enable\_sandbox. |
| <a name="output_sandbox_code_interpreter_id"></a> [sandbox\_code\_interpreter\_id](#output\_sandbox\_code\_interpreter\_id) | ID of the sandbox's Code Interpreter. Also the deployer role's dpa:sandbox-interpreter-id tag. Null without enable\_sandbox. |
| <a name="output_sandbox_security_group_id"></a> [sandbox\_security\_group\_id](#output\_sandbox\_security\_group\_id) | ID of the sandbox interpreter's security group, which has no rules. Null without enable\_sandbox. |
| <a name="output_sandbox_subnet_ids"></a> [sandbox\_subnet\_ids](#output\_sandbox\_subnet\_ids) | IDs of the sandbox VPC's two private subnets. Empty without enable\_sandbox. |
| <a name="output_sandbox_vpc_id"></a> [sandbox\_vpc\_id](#output\_sandbox\_vpc\_id) | ID of the sandbox's locked VPC. Null without enable\_sandbox. |
| <a name="output_stable_endpoint_arn"></a> [stable\_endpoint\_arn](#output\_stable\_endpoint\_arn) | ARN of the runtime's stable endpoint, which DataHub invokes. Null without base\_image\_uri. |
| <a name="output_universal_exec_role_arn"></a> [universal\_exec\_role\_arn](#output\_universal\_exec\_role\_arn) | ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it. Null without base\_image\_uri, since the role doesn't exist then. |
<!-- END_TF_DOCS -->
