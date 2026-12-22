# Checks that the whole stack fits together and the node counts make sense.
#
# Everything here is mocked: no AWS login, nothing created, and generated values
# such as IDs and policies are made up.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "997229934832"
      arn        = "arn:aws:iam::997229934832:user/test"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition  = "aws"
      dns_suffix = "amazonaws.com"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_iam_session_context" {
    defaults = {
      issuer_arn = "arn:aws:iam::997229934832:user/test"
    }
  }
}

mock_provider "helm" {}
mock_provider "tls" {}
mock_provider "time" {}
mock_provider "cloudinit" {}

run "whole_stack_plans" {
  command = plan

  assert {
    condition     = output.cluster_name == var.cluster_name
    error_message = "The cluster must be named ${var.cluster_name}: scripts/destroy.sh and the pipelines look it up by name."
  }

  assert {
    condition     = module.eks.cluster_version == var.kubernetes_version
    error_message = "The cluster must run Kubernetes ${var.kubernetes_version}."
  }

  assert {
    condition     = keys(module.eks.eks_managed_node_groups) == ["default"]
    error_message = "There should be one node group, called default."
  }
}

run "the_right_people_can_use_the_cluster" {
  command = plan

  assert {
    condition     = contains(values(var.cluster_admins), "arn:aws:iam::997229934832:role/qr-code-github-infra")
    error_message = "The infrastructure pipeline's role must be a cluster admin, or it can't install Helm charts."
  }

  assert {
    condition     = contains(values(var.cluster_viewers), "arn:aws:iam::997229934832:role/qr-code-github-plan")
    error_message = "The plan role must be able to read the cluster, or plan fails while the cluster is running."
  }

  assert {
    condition     = length(setintersection(values(var.cluster_admins), values(var.cluster_viewers))) == 0
    error_message = "Nobody should be both an admin and a viewer."
  }

  assert {
    condition     = toset(keys(module.eks.access_entries)) == setunion(keys(var.cluster_admins), keys(var.cluster_viewers))
    error_message = "Every admin and viewer, and nobody else, needs an access entry."
  }

  assert {
    condition = alltrue(concat(
      [for name in keys(var.cluster_admins) : module.eks.access_policy_associations["${name}_admin"].policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"],
      [for name in keys(var.cluster_viewers) : module.eks.access_policy_associations["${name}_view"].policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSAdminViewPolicy"],
    )) && length(module.eks.access_policy_associations) == length(var.cluster_admins) + length(var.cluster_viewers)
    error_message = "Admins must get AmazonEKSClusterAdminPolicy, viewers AmazonEKSAdminViewPolicy, and nothing else."
  }
}

run "node_counts_make_sense" {
  command = plan

  assert {
    condition     = 1 <= var.node_min_size && var.node_min_size <= var.node_desired_size && var.node_desired_size <= var.node_max_size
    error_message = "Node counts must satisfy 1 <= min <= desired <= max."
  }
}
