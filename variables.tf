variable "aws_account_id" {
  type        = string
  description = "ID of AWS account the cluster is located in."
}

variable "aws_cluster_region" {
  type        = string
  description = "Region of the cluster to be connected to CAST AI."
}

variable "aws_cluster_name" {
  type        = string
  description = "Name of the cluster to be connected to CAST AI."
}

variable "api_url" {
  type        = string
  description = "URL of alternative CAST AI API to be used during development or testing"
  default     = "https://api.cast.ai"
}

variable "castai_api_token" {
  type        = string
  description = "Optional CAST AI API token created in console.cast.ai API Access keys section. Used only when `wait_for_cluster_ready` is set to true"
  sensitive   = true
  default     = ""
}

variable "grpc_url" {
  type        = string
  description = "gRPC endpoint used by pod-pinner"
  default     = "grpc.cast.ai:443"
}

variable "kvisor_grpc_addr" {
  type        = string
  description = "CAST AI Kvisor optimized GRPC API address"
  default     = "kvisor.prod-master.cast.ai:443" // If your cluster is in the EU region, update the grpcAddr to: https://kvisor.prod-eu.cast.ai:443
}

variable "castai_helm_repository" {
  type        = string
  description = "Helm repository used when installing Cast AI Helm charts. Configurable to allow overriding the default with a different mirror."
  default     = "https://castai.github.io/helm-charts"
}

variable "kvisor_controller_extra_args" {
  type        = map(string)
  description = "⚠️ DEPRECATED: use kvisor_values instead (see example: https://github.com/castai/terraform-provider-castai/tree/master/examples/eks/eks_cluster_with_security/castai.tf ). Extra arguments for the kvisor controller. Note: kvisor 2.x no longer accepts the image-scan-*, kube-bench-* and kube-linter-* flags."
  default     = {}
}

variable "autoscaler_settings" {
  type        = any
  description = "Optional policy definitions mapped to the castai_autoscaler_policies resource"
  default     = null
}

variable "evictor_settings" {
  type        = any
  description = "Optional Evictor configuration. Supports the optional policy fields of the castai_evictor resource. Evictions stay disabled when this is null or enabled is unset."
  default     = null
}

variable "delete_nodes_on_disconnect" {
  type        = bool
  description = "Optionally delete Cast AI created nodes when the cluster is destroyed"
  default     = false
}

variable "aws_assume_role_arn" {
  type        = string
  description = "Arn of the role to be used by CAST AI for IAM access"
  default     = null
}

variable "agent_aws_iam_service_account_role_arn" {
  type        = string
  description = "Arn of the role to be used by CAST AI agent to fetch instance details. Only readonly AmazonEC2ReadOnlyAccess is needed."
  default     = ""
}

variable "agent_aws_access_key_id" {
  type        = string
  description = "AWS access key for CAST AI agent to fetch instance details."
  default     = ""
}

variable "agent_aws_secret_access_key" {
  type        = string
  description = "AWS access key secret for CAST AI agent to fetch instance details."
  default     = ""
}

variable "castai_components_labels" {
  type        = map(any)
  description = "Optional additional Kubernetes labels for CAST AI pods"
  default     = {}
}

variable "castai_components_sets" {
  type        = map(string)
  description = "Optional additional 'set' configurations for every CAST AI Helm release."
  default     = {}
}

variable "node_configurations" {
  type        = any
  description = "Map of EKS node configurations to create"
  default     = {}
}

variable "set_default_node_configuration" {
  type        = bool
  description = "Set the default node configuration to what is provided via default_node_configuration or default_node_configuration_name. Setting this to false on an existing installation removes the default node configuration."
  default     = true

  validation {
    condition     = var.set_default_node_configuration || ((var.default_node_configuration == null ? "" : var.default_node_configuration) == "" && (var.default_node_configuration_name == null ? "" : var.default_node_configuration_name) == "")
    error_message = "default_node_configuration and default_node_configuration_name must be empty when set_default_node_configuration is false."
  }
}

variable "default_node_configuration" {
  type        = string
  description = "ID of the default node configuration"
  default     = ""
}

variable "default_node_configuration_name" {
  type        = string
  description = "Name of the default node configuration"
  default     = ""

  validation {
    condition     = (var.default_node_configuration_name == null ? "" : var.default_node_configuration_name) == "" || try(contains(keys(var.node_configurations), (var.default_node_configuration_name == null ? "" : var.default_node_configuration_name)), false)
    error_message = "default_node_configuration_name must match a key in node_configurations."
  }
}

variable "node_templates" {
  type        = any
  description = "Map of node templates to create. Keys mirror the [castai_node_template](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/node_template) resource attributes."
  default     = {}
}

variable "workload_scaling_policies" {
  type        = any
  description = <<-EOT
    Map of workload scaling policies to create (passed through to castai_workload_scaling_policy).

    Apply threshold:
    - Prefer cpu/memory.apply_threshold_strategy (e.g. { type = "DEFAULT_ADAPTIVE" } for Dynamic).
    - Deprecated apply_threshold is only set when apply_threshold_strategy is absent (default 0.1).
    - If both are supplied, strategy wins and apply_threshold is omitted so older providers
      that mark the fields as conflicting do not fail.

    Min/max constraints:
    - Prefer cpu/memory.constraints for new configurations.
    - Each min/max strategy supports a single field — either constant
      (number, MiB for memory / cores for CPU) or percentage_of_original
      (number, percent of the original pod-spec request). Within a single
      min or max strategy only one of constant / percentage_of_original may
      be set.
    - Legacy cpu/memory.min and cpu/memory.max (plain numbers) are deprecated.
    - The module ensures only one style is passed through: if both legacy
      min/max and constraints are supplied for the same resource (cpu or
      memory), constraints takes precedence and the legacy min/max are
      omitted so the provider does not reject the config.

    Resource limits (console Automatic / Semi-automatic map to MULTIPLIER + flags):
    - limit.only_if_original_exist (bool) — only set limits when the workload originally had them.
    - limit.only_if_original_lower (bool) — only raise limits when original limits are lower than
      requests × multiplier.
    - Both flags are optional booleans and may be combined; see provider docs for workload_scaling_policy.

    JVM optimization:
    - jvm.auto_instrument (bool) — when true, JMX exporter is automatically injected
      into pods where a JVM runtime is detected.
    - jvm.memory.optimization (bool) — enables JVM heap-size optimization.

    Scope (per-scope-value recommendations):
    - scope.preset (string) — scope preset, e.g. "SCOPE_PRESET_INSTANCE_TYPE" (one recommendation group
      per node instance type). Requires workload-autoscaler >= 1.11.0 and the scoped recommendations
      feature to be enabled.
  EOT
  default     = {}
}

variable "workload_custom_metrics_data_sources" {
  type        = any
  description = "Map of workload custom metrics data sources to create"
  default     = {}
}

variable "install_security_agent" {
  type        = bool
  default     = false
  description = "Optional flag for installation of security agent (Kvisor - https://docs.cast.ai/docs/kvisor)"
}

variable "agent_values" {
  description = "List of YAML formatted string with agent values"
  type        = list(string)
  default     = []
}

variable "spot_handler_values" {
  description = "List of YAML formatted string with spot-handler values"
  type        = list(string)
  default     = []
}

variable "cluster_controller_values" {
  description = "List of YAML formatted string with cluster-controller values"
  type        = list(string)
  default     = []
}

variable "evictor_values" {
  description = "List of YAML formatted string with evictor values"
  type        = list(string)
  default     = []
}

variable "evictor_ext_values" {
  description = "List of YAML formatted string with evictor-ext values"
  type        = list(string)
  default     = []
}

variable "pod_pinner_values" {
  description = "List of YAML formatted string values for agent helm chart"
  type        = list(string)
  default     = []
}

variable "kvisor_values" {
  description = "List of YAML formatted string with kvisor values, see example: https://github.com/castai/terraform-provider-castai/tree/master/examples/eks/eks_cluster_with_security/castai.tf"
  type        = list(string)
  default     = []
}

variable "agent_version" {
  description = "Version of castai-agent helm chart. Default latest"
  type        = string
  default     = null
}

variable "cluster_controller_version" {
  description = "Version of castai-cluster-controller helm chart. Default latest"
  type        = string
  default     = null
}

variable "evictor_version" {
  description = "Version of castai-evictor chart. Default latest"
  type        = string
  default     = null
}

variable "evictor_ext_version" {
  description = "Version of castai-evictor-ext chart. Default latest"
  type        = string
  default     = null
}

variable "pod_pinner_version" {
  description = "Version of pod-pinner helm chart. Default latest"
  type        = string
  default     = null
}

variable "spot_handler_version" {
  description = "Version of castai-spot-handler helm chart. Default latest"
  type        = string
  default     = null
}

variable "kvisor_version" {
  description = "Version of kvisor chart. Default latest"
  type        = string
  default     = null
}

variable "kvisor_wait" {
  description = "Wait for kvisor chart to finish release"
  type        = bool
  default     = true
}

variable "wait_for_cluster_ready" {
  type        = bool
  description = "Wait for cluster to be ready before finishing the module execution, this option requires `castai_api_token` to be set"
  default     = false
}

variable "install_workload_autoscaler" {
  type        = bool
  default     = false
  description = "Optional flag for installation of workload autoscaler (https://docs.cast.ai/docs/workload-autoscaling-configuration)"
}

variable "install_workload_autoscaler_exporter" {
  type        = bool
  default     = false
  description = "Optional flag for installation of workload autoscaler exporter (custom metrics exporter)"
}

variable "install_pod_mutator" {
  type        = bool
  default     = false
  description = "Optional flag for installation of pod mutator"
}

variable "workload_autoscaler_version" {
  description = "Version of castai-workload-autoscaler helm chart. Default latest"
  type        = string
  default     = null
}

variable "workload_autoscaler_values" {
  description = "List of YAML formatted string with cluster-workload-autoscaler values"
  type        = list(string)
  default     = []
}

variable "workload_autoscaler_exporter_version" {
  description = "Version of castai-workload-autoscaler-exporter helm chart. Default latest"
  type        = string
  default     = null
}

variable "workload_autoscaler_exporter_values" {
  description = "List of YAML formatted string with workload-autoscaler-exporter values"
  type        = list(string)
  default     = []
}

variable "install_egressd" {
  type        = bool
  default     = false
  description = "Optional flag for installation of Egressd (Network cost monitoring) (https://docs.cast.ai/docs/network-cost)"
}

variable "egressd_version" {
  description = "Version of castai-egressd helm chart. Default latest"
  type        = string
  default     = null
}

variable "egressd_values" {
  description = "List of YAML formatted string with egressd values"
  type        = list(string)
  default     = []
}

variable "install_live" {
  type        = bool
  default     = true
  description = "Optional flag for installation of CAST AI Live (https://docs.cast.ai/docs/clm-getting-started). Default is true"
}

variable "install_live_cni" {
  type        = bool
  default     = true
  description = "Optional flag for installing CAST AI aws-vpc-cni fork for CAST AI Live. Default is true"
}

variable "live_version" {
  description = "Version of castai-live helm chart. Default latest"
  type        = string
  default     = null
}

variable "live_values" {
  description = "List of YAML formatted string with castai-live values"
  type        = list(string)
  default     = []
}

variable "self_managed" {
  type        = bool
  default     = false
  description = "Whether CAST AI components' upgrades are managed by a customer; by default upgrades are managed CAST AI central system. WARNING: changing this after the module was created is not supported."
}

variable "pod_mutator_version" {
  description = "Version of castai-pod-mutator helm chart. Default latest"
  type        = string
  default     = null
}

variable "pod_mutator_values" {
  description = "List of YAML formatted string values for pod-mutator helm chart"
  type        = list(string)
  default     = []
}

variable "organization_id" {
  description = "DEPRECATED (required only for pod mutator v0.0.25 and older): CAST AI Organization ID"
  type        = string
  default     = ""
}

variable "install_ai_optimizer" {
  type        = bool
  default     = false
  description = "Optional flag for installation of AI Optimizer (https://docs.cast.ai/docs/getting-started-ai)"
}

variable "ai_optimizer_version" {
  description = "Version of castai-ai-optimizer helm chart. Default latest"
  type        = string
  default     = null
}

variable "ai_optimizer_values" {
  description = "List of YAML formatted string with ai-optimizer values"
  type        = list(string)
  default     = []
}

variable "install_omni" {
  type        = bool
  default     = false
  description = "Optional flag for installation of Omni product"
}

variable "omni_reserved_subnet_cidrs" {
  description = "List of reserved subnet CIDRs that should not be allocated by Liqo IPAM (e.g. VPC peering CIDRs)"
  type        = list(string)
  default     = []
}

variable "omni_storage_provider" {
  description = "Storage provider (storageclass) used by Omni edge clusters control planes (k0s etcd PVCs). If null, defaults to the omni-cluster module default (`gp3` for EKS). Override when your cluster uses a different storage class name."
  type        = string
  default     = null
}

variable "omni_loadbalancer_provider" {
  description = "LoadBalancer provider for Omni edge clusters control planes. This setting is used only for EKS clusters (accepted values are `nlb` and `external`). If null, defaults to the omni-cluster module default (`external` for EKS)."
  type        = string
  default     = null
}

variable "install_helm_apps" {
  type        = bool
  default     = true
  description = "Optional flag to disable installation of all CAST AI Helm charts. When set to false, only the CAST AI cluster registration resources are created."
}

variable "overwrite_existing_helm_releases" {
  type        = bool
  default     = false
  description = "Optional flag to enable upgrade_install on all CAST AI Helm releases. When set to true, Helm will upgrade an existing release instead of failing with 'cannot re-use a name that is still in use'. Useful when Helm releases already exist in the cluster but are not tracked in Terraform state."
}

variable "workload_autoscaler_keep_crds" {
  type        = bool
  default     = false
  description = "Install workload-autoscaler Helm Release in \"keep CRDs\" mode, so even it it's uninstalled, its CRDs and CRs will be retained. Necessary during migrating to the Cast AI Umbrella Helm chart."
}

variable "umbrella_enabled" {
  type        = bool
  default     = false
  description = "Use Cast AI Umbrella Helm chart instead of standalone charts. See https://github.com/castai/terraform-provider-castai/tree/master/docs/umbrella-migration"
  validation {
    condition     = !(var.umbrella_enabled && !var.workload_autoscaler_keep_crds)
    error_message = "When setting umbrella_enabled=true, you must also have set workload_autoscaler_keep_crds=true and APPLIED THAT CHANGE SEPARATELY FIRST!"
  }
}

variable "umbrella_version" {
  type        = string
  description = "Version of Cast AI Umbrella Helm chart to use. If not specified, the latest version will be used."
  default     = null
}

variable "install_storage_autoscaler" {
  type        = bool
  default     = false
  description = "Optional flag for installation of storage autoscaler (https://docs.cast.ai/docs/storage-introduction)"
}

variable "storage_autoscaler_version" {
  description = "Version of castai-storage-autoscaler helm chart. Default latest"
  type        = string
  default     = null
}

variable "storage_autoscaler_values" {
  description = "List of YAML formatted string values for castai-storage-autoscaler helm chart"
  type        = list(string)
  default     = []
}
