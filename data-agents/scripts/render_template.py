#!/usr/bin/env python3
"""Render template.yaml into the resources it creates, for the parity test.

The data-agents module and template.yaml are two implementations of the same
foundation. This script evaluates the template's intrinsic functions for the fixed
inputs in tests/parity.tftest.hcl and writes what each resource would be: names,
paths, policy documents and tags. tests/parity.tftest.hcl then checks the module
against it, with a mocked AWS provider (no AWS access needed).

    python3 scripts/render_template.py > tests/expected.json
    terraform init && terraform test

Needs PyYAML. Resources only the template has (the runtime-ready waiter) are listed
in TEMPLATE_ONLY and left out.
"""

import json
import re
import sys
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent.parent

# Keep in step with tests/parity.tftest.hcl.
CONTEXT = {
    "AWS::AccountId": "123456789012",
    "AWS::Region": "us-west-2",
    "AWS::Partition": "aws",
}
PARAMETERS = {
    "NamePrefix": "dpa",
    "TrustedDeployerPrincipalArn": "arn:aws:iam::210987654321:role/data-agents-manager",
    "ExternalId": "parity-external-id",
    "TenantId": "parity-tenant",
    "BaseImageUri": "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:" + "0" * 64,
    "EnableTransactionSearch": "true",
    "TransactionSearchIndexingPercentage": 7,
    "NoncurrentArtifactRetentionDays": 30,
}
STACK_TAGS = {"Team": "data-platform"}
# What the mocked provider returns for the runtime and its endpoints.
ATTRIBUTES = {
    "UniversalRuntime.AgentRuntimeId": "dpa_universal-PARITY",
    "UniversalRuntime.AgentRuntimeArn": "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY",
    "StableEndpoint.AgentRuntimeEndpointArn": "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY/runtime-endpoint/stable",
    "PreviousEndpoint.AgentRuntimeEndpointArn": "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY/runtime-endpoint/previous",
}
TEMPLATE_ONLY = {"RuntimeWaiterLogGroup", "RuntimeWaiterRole", "RuntimeWaiterFunction", "UniversalRuntimeReady"}


class Tag:
    def __init__(self, name, value):
        self.name, self.value = name, value


def _construct(loader, suffix, node):
    if isinstance(node, yaml.ScalarNode):
        value = loader.construct_scalar(node)
    elif isinstance(node, yaml.SequenceNode):
        value = loader.construct_sequence(node, deep=True)
    else:
        value = loader.construct_mapping(node, deep=True)
    return Tag(suffix, value)


class Loader(yaml.SafeLoader):
    pass


Loader.add_multi_constructor("!", _construct)


class Renderer:
    def __init__(self, template):
        self.t = template
        self.params = {k: str(v) for k, v in PARAMETERS.items()}
        for name, spec in template["Parameters"].items():
            self.params.setdefault(name, str(spec.get("Default", "")))
        self.conditions = {}

    def condition(self, name):
        if name not in self.conditions:
            self.conditions[name] = bool(self.eval(self.t["Conditions"][name]))
        return self.conditions[name]

    def ref(self, name):
        if name in CONTEXT:
            return CONTEXT[name]
        if name in self.params:
            return self.params[name]
        if name == "AWS::NoValue":
            return None
        return f"{{Ref:{name}}}"

    def getatt(self, path):
        return ATTRIBUTES.get(path, f"{{GetAtt:{path}}}")

    def sub(self, text, extra):
        def repl(match):
            key = match.group(1)
            if key.startswith("!"):
                return "${" + key[1:] + "}"
            if key in extra:
                return str(extra[key])
            if "." in key:
                return self.getatt(key)
            return str(self.ref(key))

        return re.sub(r"\$\{([^}]+)\}", repl, text)

    def eval(self, node):
        if isinstance(node, Tag):
            n, v = node.name, node.value
            if n == "Ref":
                return self.ref(v)
            if n == "Sub":
                if isinstance(v, list):
                    extra = {k: self.eval(x) for k, x in v[1].items()}
                    return self.sub(v[0], extra)
                return self.sub(v, {})
            if n == "GetAtt":
                return self.getatt(v if isinstance(v, str) else ".".join(v))
            if n == "If":
                return self.eval(v[1] if self.condition(v[0]) else v[2])
            if n == "Equals":
                return self.eval(v[0]) == self.eval(v[1])
            if n == "Not":
                return not self.eval(v[0])
            if n == "And":
                return all(self.eval(x) for x in v)
            if n == "Condition":
                return self.condition(v)
            if n == "Select":
                return self.eval(v[1])[int(v[0])]
            if n == "Split":
                return self.eval(v[1]).split(v[0])
            if n == "FindInMap":
                return self.t["Mappings"][v[0]][v[1]][v[2]]
            raise ValueError(f"unsupported intrinsic !{n}")
        if isinstance(node, dict):
            if len(node) == 1:
                key = next(iter(node))
                if key == "Ref" or key.startswith("Fn::"):
                    return self.eval(Tag(key.replace("Fn::", ""), node[key]))
            out = {k: self.eval(v) for k, v in node.items()}
            return {k: v for k, v in out.items() if v is not None}
        if isinstance(node, list):
            return [x for x in (self.eval(i) for i in node) if x is not None]
        return node

    def resources(self):
        for name, spec in self.t["Resources"].items():
            if name in TEMPLATE_ONLY:
                continue
            if "Condition" in spec and not self.condition(spec["Condition"]):
                continue
            yield name, spec["Type"], self.eval(spec.get("Properties", {}))


def policy(doc):
    return json.loads(doc) if isinstance(doc, str) else doc


def tags(props, propagate=True):
    raw = props.get("Tags", {})
    if isinstance(raw, list):
        raw = {t["Key"]: t["Value"] for t in raw}
    return {**(STACK_TAGS if propagate else {}), **raw}


def main():
    template = yaml.load((HERE / "template.yaml").read_text(), Loader=Loader)
    r = Renderer(template)
    out = {
        "foundation_version": template["Mappings"]["Foundation"]["Version"]["Number"],
        "buckets": {},
        "iam_policies": {},
        "iam_roles": {},
        "runtime": None,
        "endpoints": {},
        "resource_policies": {},
        "log_resource_policies": {},
        "transaction_search_indexing_percentage": None,
    }
    names = {}
    for name, rtype, props in r.resources():
        if rtype == "AWS::S3::Bucket":
            rule = props.get("LifecycleConfiguration", {}).get("Rules", [{}])[0]
            out["buckets"][props["BucketName"]] = {
                "tags": tags(props),
                "noncurrent_days": _int(rule.get("NoncurrentVersionExpiration", {}).get("NoncurrentDays")),
            }
            names[name] = props["BucketName"]
        elif rtype == "AWS::S3::BucketPolicy":
            bucket = props["Bucket"]
            out["buckets"].setdefault(bucket, {})["policy"] = policy(props["PolicyDocument"])
        elif rtype == "AWS::IAM::ManagedPolicy":
            out["iam_policies"][props["ManagedPolicyName"]] = {
                "path": props["Path"],
                "description": props.get("Description"),
                "policy": policy(props["PolicyDocument"]),
                # CloudFormation doesn't propagate stack tags to managed policies
                # (checked live); the module tags them anyway.
                "tags": tags(props, propagate=False),
            }
            names[name] = props["ManagedPolicyName"]
        elif rtype == "AWS::IAM::Role":
            out["iam_roles"][props["RoleName"]] = {
                "path": props["Path"],
                "description": props.get("Description"),
                "assume_role_policy": policy(props["AssumeRolePolicyDocument"]),
                "max_session_duration": props.get("MaxSessionDuration", 3600),
                "permissions_boundary": props.get("PermissionsBoundary"),
                "managed_policies": props.get("ManagedPolicyArns", []),
                "inline_policies": {p["PolicyName"]: policy(p["PolicyDocument"]) for p in props.get("Policies", [])},
                "tags": tags(props),
            }
        elif rtype == "AWS::BedrockAgentCore::Runtime":
            out["runtime"] = {
                "name": props["AgentRuntimeName"],
                "description": props.get("Description"),
                "container_uri": props["AgentRuntimeArtifact"]["ContainerConfiguration"]["ContainerUri"],
                "platform_version": props.get("PlatformVersion"),
                "network_mode": props["NetworkConfiguration"]["NetworkMode"],
                "server_protocol": props.get("ProtocolConfiguration"),
                "idle_runtime_session_timeout": props["LifecycleConfiguration"]["IdleRuntimeSessionTimeout"],
                "max_lifetime": props["LifecycleConfiguration"]["MaxLifetime"],
                "tags": tags(props),
            }
        elif rtype == "AWS::BedrockAgentCore::RuntimeEndpoint":
            out["endpoints"][props["Name"]] = {
                "version": props["AgentRuntimeVersion"],
                "description": props.get("Description"),
                "tags": tags(props),
            }
        elif rtype == "AWS::BedrockAgentCore::ResourcePolicy":
            out["resource_policies"][props["ResourceArn"]] = policy(props["Policy"])
        elif rtype == "AWS::Logs::ResourcePolicy":
            out["log_resource_policies"][props["PolicyName"]] = policy(props["PolicyDocument"])
        elif rtype == "AWS::XRay::TransactionSearchConfig":
            out["transaction_search_indexing_percentage"] = int(props["IndexingPercentage"])
        else:
            sys.exit(f"render_template.py doesn't know {rtype} ({name}): add it here and to the parity test")

    # Managed policy references resolve to the policy's ARN.
    for role in out["iam_roles"].values():
        for key in ("permissions_boundary",):
            if role[key] and role[key].startswith("{Ref:"):
                role[key] = _policy_arn(names[role[key][5:-1]], out)
        role["managed_policies"] = [
            _policy_arn(names[p[5:-1]], out) if p.startswith("{Ref:") else p for p in role["managed_policies"]
        ]
    for bucket in out["buckets"].values():
        if "policy" in bucket:
            text = json.dumps(bucket["policy"])
            for logical, real in names.items():
                text = text.replace(f"{{GetAtt:{logical}.Arn}}", f"arn:aws:s3:::{real}")
            bucket["policy"] = json.loads(text)
    for key in [k for k in out["buckets"] if k.startswith("{Ref:")]:
        out["buckets"][names[key[5:-1]]].update(out["buckets"].pop(key))
    json.dump(out, sys.stdout, indent=2, sort_keys=True)
    sys.stdout.write("\n")


def _int(value):
    return None if value is None else int(value)


def _policy_arn(name, out):
    path = out["iam_policies"][name]["path"]
    return f"arn:aws:iam::{CONTEXT['AWS::AccountId']}:policy{path}{name}"


if __name__ == "__main__":
    main()
