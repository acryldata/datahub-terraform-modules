# Plan-time checks with a mocked AWS provider: no AWS access needed.
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_partition" { defaults = { partition = "aws", dns_suffix = "amazonaws.com" } }
  mock_data "aws_region" { defaults = { name = "us-west-2" } }
  mock_data "aws_iam_policy_document" { defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" } }
}

variables {
  datahub      = { url = "https://example.acryl.io/gms" }
  subnet_ids   = ["subnet-12345678"]
  cluster_name = "test"
}

run "readonly_root_filesystem_off" {
  command = plan

  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.readonlyRootFilesystem == false
    error_message = "The root filesystem should stay writable by default."
  }
  assert {
    condition     = length(module.ecs_service.container_definitions["dh-remote-executor"].container_definition.mountPoints) == 0
    error_message = "No /tmp volume should be mounted by default."
  }
  assert {
    condition     = length(setintersection([for e in module.ecs_service.container_definitions["dh-remote-executor"].container_definition.environment : e.name], ["HOME", "UV_CACHE_DIR"])) == 0
    error_message = "HOME and UV_CACHE_DIR should not be set by default."
  }
  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.linuxParameters.initProcessEnabled == true
    error_message = "The init process should stay on by default."
  }
}

run "readonly_root_filesystem_on" {
  command = plan

  variables {
    readonly_root_filesystem = true
  }

  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.readonlyRootFilesystem == true
    error_message = "The root filesystem should be read-only."
  }
  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.mountPoints[0].containerPath == "/tmp"
    error_message = "A writable volume should be mounted at /tmp."
  }
  assert {
    condition     = [for e in module.ecs_service.container_definitions["dh-remote-executor"].container_definition.environment : e.value if e.name == "UV_CACHE_DIR"] == ["/tmp/uv-cache"]
    error_message = "UV_CACHE_DIR should be set once, under /tmp."
  }
  assert {
    condition     = [for e in module.ecs_service.container_definitions["dh-remote-executor"].container_definition.environment : e.value if e.name == "HOME"] == ["/tmp"]
    error_message = "HOME should be set once, to /tmp."
  }
  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.linuxParameters.initProcessEnabled == true
    error_message = "The init process should stay on when ECS Exec is turned off by the read-only root."
  }
  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.user == "0"
    error_message = "The /tmp volume is root-owned (0755): read-only mode needs the container to run as root."
  }
}

run "readonly_root_filesystem_on_with_own_env" {
  command = plan

  variables {
    readonly_root_filesystem = true
    environment = [
      { name = "UV_CACHE_DIR", value = "/tmp/custom-uv" },
      { name = "HOME", value = "/tmp/custom-home" },
    ]
  }

  assert {
    condition     = [for e in module.ecs_service.container_definitions["dh-remote-executor"].container_definition.environment : e.value if e.name == "UV_CACHE_DIR"] == ["/tmp/custom-uv"]
    error_message = "A UV_CACHE_DIR set in environment should be the only one."
  }
  assert {
    condition     = [for e in module.ecs_service.container_definitions["dh-remote-executor"].container_definition.environment : e.value if e.name == "HOME"] == ["/tmp/custom-home"]
    error_message = "A HOME set in environment should be the only one."
  }
}

run "execute_command_off" {
  command = plan

  variables {
    enable_execute_command = false
  }

  assert {
    condition     = module.ecs_service.container_definitions["dh-remote-executor"].container_definition.linuxParameters.initProcessEnabled == false
    error_message = "An explicit enable_execute_command = false should turn the init process off."
  }
}
