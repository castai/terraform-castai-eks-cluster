<a href="https://cast.ai">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/full-logo-white.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/full-logo-black.svg">
    <img src=".github/full-logo-black.svg" alt="Cast AI logo" title="Cast AI" align="right" height="50">
  </picture>
</a>

Terraform module for connecting an AWS EKS cluster to CAST AI
==================

Website: <https://www.cast.ai>

Requirements
------------

- [Terraform](https://www.terraform.io/downloads.html) 1.9+

Using the module
------------

A module to connect an EKS cluster to CAST AI.

Requires `castai/castai` and `hashicorp/aws` providers to be configured.

```hcl
module "castai-eks-cluster" {
  source = "castai/eks-cluster/castai"

  aws_account_id     = var.aws_account_id
  aws_cluster_region = var.cluster_region
  aws_cluster_name   = var.cluster_id

  aws_assume_role_arn      = module.castai-eks-role-iam.role_arn

  // Default node configuration will be used for all CAST provisioned nodes unless specific configuration is requested.
  default_node_configuration = module.cast-eks-cluster.castai_node_configurations["default"]

  node_configurations = {
    default = {
      subnets                   = module.vpc.private_subnets
      dns_cluster_ip            = "10.100.0.10"
      instance_profile_role_arn = var.instance_profile_arn
      ssh_public_key            = var.ssh_public_key
      security_groups           = [
        module.eks.node_security_group_id,
      ]
      tags = {
        "team" : "core"
      }
      init_script   = base64encode(var.init_script)
      docker_config = jsonencode({
        "insecure-registries"      = ["registry.com:5000"],
        "max-concurrent-downloads" = 10
      })
      kubelet_config = jsonencode({
        "registryBurst" : 20,
        "registryPullQPS" : 10
      })
      container_runtime = "dockerd"
    }
  }

  node_templates = {
    spot_tmpl = {
      configuration_id = module.cast-eks-cluster.castai_node_configurations["default"]

      should_taint = true

      custom_labels = {
        custom-label-key-1 = "custom-label-value-1"
        custom-label-key-2 = "custom-label-value-2"
      }

      custom_taints = [
        {
          key   = "custom-taint-key-1"
          value = "custom-taint-value-1"
        },
        {
          key   = "custom-taint-key-2"
          value = "custom-taint-value-2"
        }
      ]

      constraints = {
        fallback_restore_rate_seconds = 1800
        spot                          = true
        use_spot_fallbacks            = true
        min_cpu                       = 4
        max_cpu                       = 100
        instance_families             = {
          exclude = ["m5"]
        }
        compute_optimized_state = "disabled"
        storage_optimized_state = "disabled"
        is_gpu_only              = false
        architectures            = ["amd64"]

        gpu = {
          fractional_gpus = "enabled"
        }
      }
      gpu = {
        default_shared_clients_per_gpu = 9
        enable_time_sharing            = true

        sharing_configuration = [
          {
            gpu_name = "A100"
            shared_clients_per_gpu = 11
          },
          {
            gpu_name = "L4"
            shared_clients_per_gpu = 5
          },
          {
            gpu_name = "T4"
            shared_clients_per_gpu = 3
          }
        ]
      }
    }
  }

  autoscaler_settings = {
    enabled                                 = true
    node_templates_partial_matching_enabled = false

    unschedulable_pods = {
      enabled = true
    }

    node_downscaler = {
      enabled = true

      empty_nodes = {
        enabled = true
      }

      evictor = {
        aggressive_mode           = false
        cycle_interval            = "5s10s"
        dry_run                   = false
        enabled                   = true
        node_grace_period_minutes = 10
        scoped_mode               = false
      }
    }

    cluster_limits = {
      enabled = true

      cpu = {
        max_cores = 20
        min_cores = 1
      }
    }
  }

  workload_scaling_policies = {
    default = {
      apply_type        = "IMMEDIATE"
      management_option = "MANAGED"

      cpu = {
        function                 = "QUANTILE"
        args                     = ["0.9"]
        overhead                 = 0.15
        look_back_period_seconds = 172800

        # Prefer the new constraints block. Within each min/max strategy only
        # one of `constant` or `percentage_of_original` may be set. Legacy
        # `min`/`max` (plain numbers) are still accepted for backward
        # compatibility, but if both legacy `min`/`max` and `constraints`
        # are supplied for the same resource, `constraints` takes precedence
        # and the module omits the legacy `min`/`max` so the provider does
        # not reject the config.
        constraints = {
          min = {
            constant = 0.1
          }
          max = {
            constant = 2.0
          }
        }

        # Dynamic change sensitivity (omit apply_threshold when strategy is set)
        apply_threshold_strategy = {
          type = "DEFAULT_ADAPTIVE"
        }
        # Semi-automatic CPU limits
        limit = {
          type                   = "MULTIPLIER"
          multiplier             = 1.5
          only_if_original_exist = true
          only_if_original_lower = true
        }
      }

      memory = {
        function                 = "MAX"
        overhead                 = 0.35
        look_back_period_seconds = 172800

        limit = {
          type = "NO_LIMIT"
        }
      }

      assignment_rules = {
        rules = [
          {
            namespace = {
              names = ["default", "kube-system"]
            }
          },
          {
            workload = {
              gvk = ["Deployment", "StatefulSet"]
              labels_expressions = [
                {
                  key      = "region"
                  operator = "NotIn"
                  values   = ["eu-west-1", "eu-west-2"]
                },
                {
                  key      = "helm.sh/chart"
                  operator = "Exists"
                }
              ]
            }
          }
        ]
      }

      startup = {
        period_seconds = 300
        two_phase_recommendations = {
          enabled = true
          requests_on_startup = {
            cpu_cores  = 0.5
            memory_gib = 1.5
          }
        }
      }

      predictive_scaling = {
        cpu = {
          enabled = true
        }
      }

      jvm = {
        auto_instrument = true
        memory = {
          optimization = true
        }
      }

      anomaly_detection = {
        cpu_pressure = {
          cpu_stall_threshold_percentage = 50
          min_pressured_pod_percentage   = 30
        }
        infinite_memory_scaling = {
          enabled = false
        }
      }

      excluded_containers = ["container-1", "container-2"]

      # Convert existing HPA utilization (%) targets to AverageValue using the
      # workload's original container requests. Ignored if HPA management is enabled.
      hpa_converters = [
        {
          type = "AVERAGE_VALUE_FROM_ORIGINAL_REQUESTS"
        }
      ]
    }
  }

  workload_custom_metrics_data_sources = {
    my-prometheus = {
      prometheus = {
        url     = "http://prometheus-server.monitoring.svc.cluster.local:9090"
        timeout = "30s"
        presets = ["jvm"]

        metrics = [
          {
            name  = "http_requests_total"
            query = "sum(rate(http_requests_total[5m])) by (pod)"
          }
        ]
      }
    }
  }
}
```

Migrating from 2.x.x to 3.x.x
------------

Existing configuration:

```hcl
module "castai-eks-cluster" {
  // ...
  
  subnets                   = module.vpc.private_subnets
  dns_cluster_ip            = "10.100.0.10"
  instance_profile_role_arn = var.instance_profile_arn
  ssh_public_key            = var.ssh_public_key
  override_security_groups  = [
    module.eks.node_security_group_id,
  ]
  tags = {
    "team" : "core"
  }
}
```

New configuration:

```hcl
module "castai-eks-cluster" {
  // ...
  
  // Default node configuration will be used for all CAST provisioned nodes unless specific configuration is requested.
  default_node_configuration = module.cast-eks-cluster.castai_node_configurations["default"]

  node_configurations = {
    default = {
      subnets                   = module.vpc.private_subnets
      dns_cluster_ip            = "10.100.0.10"
      instance_profile_role_arn = var.instance_profile_arn
      ssh_public_key            = var.ssh_public_key
      security_groups           = [
        module.eks.node_security_group_id,
      ]
      tags = {
        "team" : "core"
      }
    }
  }
}

```

Migrating from 5.x.x to 6.x.x
------------

Existing configuration:

```hcl
module "castai-eks-cluster" {
  // ...

  node_templates = {
    // ...
  }
  autoscaler_policies_json = <<-EOT
    {
        "enabled": true,
        "unschedulablePods": {
            "enabled": true
        },
        "spotInstances": {
            "enabled": true,
            "clouds": ["aws"],
            "spotBackups": {
                "enabled": true
            },
            "spotDiversityEnabled": false,
            "spotDiversityPriceIncreaseLimitPercent": 20,
            "spotInterruptionPredictions": {
              "enabled": true,
              "type": "AWSRebalanceRecommendations"
            }
        },
        "nodeDownscaler": {
            "enabled": true,
            "emptyNodes": {
                "enabled": true
            },
            "evictor": {
                "aggressiveMode": true,
                "cycleInterval": "5m10s",
                "dryRun": false,
                "enabled": true,
                "nodeGracePeriodMinutes": 10,
                "scopedMode": false
            }
        }
    }
  EOT
}
```

New configuration:

```hcl
module "castai-eks-cluster" {
  // ...

  node_templates = {
    default_by_castai = {
      name = "default-by-castai"
      configuration_id = module.castai-eks-cluster.castai_node_configurations["default"]
      is_default   = true
      should_taint = false

      constraints = {
        on_demand          = true
        spot               = true
        use_spot_fallbacks = true

        enable_spot_diversity                       = false
        spot_diversity_price_increase_limit_percent = 20

        spot_interruption_predictions_enabled = true
        spot_interruption_predictions_type = "aws-rebalance-recommendations"
      }
    }
  }
  autoscaler_policies_json = <<-EOT
    {
        "enabled": true,
        "unschedulablePods": {
            "enabled": true
        },
        "nodeDownscaler": {
            "enabled": true,
            "emptyNodes": {
                "enabled": true
            },
            "evictor": {
                "aggressiveMode": true,
                "cycleInterval": "5m10s",
                "dryRun": false,
                "enabled": true,
                "nodeGracePeriodMinutes": 10,
                "scopedMode": false
            }
        }
    }
  EOT
}

```

Migrating from 6.x.x to 7.x.x
---------------------------

Version 7.x.x changes:
- Removed `custom_label` attribute in `castai_node_template` resource. Use `custom_labels` instead.

Old configuration:

```terraform
module "castai-eks-cluster" {
  // ...

  node_templates = {
    spot_tmpl = {
      custom_label = {
        key = "custom-label-key-1"
        value = "custom-label-value-1"
      }
    }
  }
}
```

New configuration:

```terraform
module "castai-eks-cluster" {
  // ...

  node_templates = {
    spot_tmpl = {
      custom_labels = {
        custom-label-key-1 = "custom-label-value-1"
      }
    }
  }
}
```

Migrating from 7.x.x to 8.x.x
---------------------------

Version 8.x.x changed:
- Removed `compute_optimized` and `storage_optimized` attributes in `castai_node_template` resource, `constraints` object. Use `compute_optimized_state` and `storage_optimized_state` instead.

Old configuration:

```terraform
module "castai-eks-cluster" {
  node_templates = {
    spot_tmpl = {
      constraints = {
        compute_optimized = false
        storage_optimized = true
      }
    }
  }
}
```

New configuration:

```terraform
module "castai-eks-cluster" {
  node_templates = {
    spot_tmpl = {
      constraints = {
        compute_optimized_state = "disabled"
        storage_optimized_state = "enabled"
      }
    }
  }
}
```

Migrating from 9.x.x to 9.3.x
---------------------------

Version 9.3.x changed:
- Deprecated `autoscaler_policies_json` attribute. Use `autoscaler_settings` instead.

Old configuration:

```hcl
module "castai-eks-cluster" {
  autoscaler_policies_json = <<-EOT
    {
        "enabled": true,
        "unschedulablePods": {
            "enabled": true
        },
        "nodeDownscaler": {
            "enabled": true,
            "emptyNodes": {
                "enabled": true
            },
            "evictor": {
                "aggressiveMode": false,
                "cycleInterval": "5m10s",
                "dryRun": false,
                "enabled": true,
                "nodeGracePeriodMinutes": 10,
                "scopedMode": false
            }
        },
        "nodeTemplatesPartialMatchingEnabled": false,
        "clusterLimits": {
            "cpu": {
                "maxCores": 20,
                "minCores": 1
            },
            "enabled": true
        }
    }
  EOT
}
```

New configuration:

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    enabled                                 = true
    node_templates_partial_matching_enabled = false

    unschedulable_pods = {
      enabled = true
    }

    node_downscaler = {
      enabled = true

      empty_nodes = {
        enabled = true
      }

      evictor = {
        aggressive_mode           = false
        cycle_interval            = "5m10s"
        dry_run                   = false
        enabled                   = true
        node_grace_period_minutes = 10
        scoped_mode               = false
      }
    }

    cluster_limits = {
      enabled = true

      cpu = {
        max_cores = 20
        min_cores = 1
      }
    }
  }
}
```

Migrating from 13.x.x to 14.x.x
---------------------------

Version 14.x.x removes deprecated fields that were deprecated in CAST.AI provider v7.9.3+. These settings have been moved to `node_templates` and `autoscaler_settings` for better configuration management.

### Removed Fields

#### `autoscaler_policies_json` variable (deprecated since v9.3.x)
- **Removed**: The entire `autoscaler_policies_json` variable and attribute
- **Replacement**: Use the structured `autoscaler_settings` block instead

#### Fields removed from `autoscaler_settings.unschedulable_pods`:
- `headroom` - replaced with low-priority placeholder workloads
- `headroom_spot` - replaced with low-priority placeholder workloads
- `node_constraints` - moved to `node_templates.constraints`
- `custom_instances_enabled` - moved to `node_templates`

#### Entire blocks removed:
- `spot_instances` - moved to `node_templates.constraints`

### Migration Examples

#### Migrating from `autoscaler_policies_json` to `autoscaler_settings`

**Old configuration (removed):**

```hcl
module "castai-eks-cluster" {
  autoscaler_policies_json = <<-EOT
    {
        "enabled": true,
        "unschedulablePods": {
            "enabled": true
        },
        "nodeDownscaler": {
            "enabled": true,
            "emptyNodes": {
                "enabled": true
            },
            "evictor": {
                "aggressiveMode": false,
                "cycleInterval": "5m10s",
                "dryRun": false,
                "enabled": true,
                "nodeGracePeriodMinutes": 10,
                "scopedMode": false
            }
        },
        "clusterLimits": {
            "cpu": {
                "maxCores": 20,
                "minCores": 1
            },
            "enabled": true
        }
    }
  EOT
}
```

**New configuration:**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    enabled = true

    unschedulable_pods = {
      enabled = true
    }

    node_downscaler = {
      enabled = true

      empty_nodes = {
        enabled = true
      }

      evictor = {
        aggressive_mode           = false
        cycle_interval            = "5m10s"
        dry_run                   = false
        enabled                   = true
        node_grace_period_minutes = 10
        scoped_mode               = false
      }
    }

    cluster_limits = {
      enabled = true

      cpu = {
        max_cores = 20
        min_cores = 1
      }
    }
  }
}
```

#### Headroom Configuration

**Old configuration (removed):**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    unschedulable_pods = {
      headroom = {
        enabled           = true
        cpu_percentage    = 10
        memory_percentage = 10
      }
      headroom_spot = {
        enabled           = true
        cpu_percentage    = 10
        memory_percentage = 10
      }
    }
  }
}
```

**New configuration:**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    unschedulable_pods = {
      enabled = true
    }
  }
}

# Deploy low-priority placeholder workloads instead
# See: https://docs.cast.ai/docs/autoscaler-faq#how-can-i-maintain-cluster-headroom
```

#### Node Constraints Configuration

**Old configuration (removed):**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    unschedulable_pods = {
      enabled                  = true
      custom_instances_enabled = true
      node_constraints = {
        enabled       = true
        min_cpu_cores = 2
        max_cpu_cores = 16
        min_ram_mib   = 4096
        max_ram_mib   = 32768
      }
    }
  }
}
```

**New configuration:**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    unschedulable_pods = {
      enabled = true
    }
  }

  # Move constraints to node template
  node_templates = {
    default = {
      configuration_id = module.castai-eks-cluster.castai_node_configurations["default"]
      is_default       = true

      constraints = {
        min_cpu    = 2
        max_cpu    = 16
        min_memory = 4096
        max_memory = 32768
      }
    }
  }
}
```

#### Spot Instance Configuration

**Old configuration (removed):**

```hcl
module "castai-eks-cluster" {
  autoscaler_settings = {
    spot_instances = {
      enabled                             = true
      max_reclaim_rate                    = 10
      spot_diversity_enabled              = true
      spot_diversity_price_increase_limit = 20

      spot_backups = {
        enabled                          = true
        spot_backup_restore_rate_seconds = 1800
      }

      spot_interruption_predictions = {
        enabled                            = true
        spot_interruption_predictions_type = "aws-rebalance-recommendations"
      }
    }
  }
}
```

**New configuration:**

```hcl
module "castai-eks-cluster" {
  node_templates = {
    default = {
      configuration_id = module.castai-eks-cluster.castai_node_configurations["default"]
      is_default       = true

      constraints = {
        spot                                          = true
        use_spot_fallbacks                            = true
        fallback_restore_rate_seconds                 = 1800
        enable_spot_diversity                         = true
        spot_diversity_price_increase_limit_percent   = 20
        spot_interruption_predictions_enabled         = true
        spot_interruption_predictions_type            = "aws-rebalance-recommendations"
      }
    }
  }
}
```

#### Complete Migration Example

**Before (v13.x.x):**

```hcl
module "castai-eks-cluster" {
  source = "castai/eks-cluster/castai"

  autoscaler_settings = {
    enabled = true

    unschedulable_pods = {
      enabled                  = true
      custom_instances_enabled = true

      headroom = {
        enabled           = true
        cpu_percentage    = 10
        memory_percentage = 10
      }

      node_constraints = {
        min_cpu_cores = 4
        max_cpu_cores = 32
      }
    }

    spot_instances = {
      enabled = true
      spot_backups = {
        enabled = true
      }
    }
  }
}
```

**After (v14.x.x):**

```hcl
module "castai-eks-cluster" {
  source = "castai/eks-cluster/castai"

  autoscaler_settings = {
    enabled = true

    unschedulable_pods = {
      enabled = true
    }
  }

  node_templates = {
    default = {
      configuration_id = module.castai-eks-cluster.castai_node_configurations["default"]
      is_default       = true

      constraints = {
        min_cpu            = 4
        max_cpu            = 32
        spot               = true
        use_spot_fallbacks = true
      }
    }
  }
}

# For headroom: Deploy low-priority placeholder workloads
# See: https://docs.cast.ai/docs/autoscaler-faq#how-can-i-maintain-cluster-headroom
```

### Field Mapping Reference

| Old Field (Removed) | New Field (node_templates.constraints) |
|---------------------|----------------------------------------|
| `unschedulable_pods.node_constraints.min_cpu_cores` | `min_cpu` |
| `unschedulable_pods.node_constraints.max_cpu_cores` | `max_cpu` |
| `unschedulable_pods.node_constraints.min_ram_mib` | `min_memory` |
| `unschedulable_pods.node_constraints.max_ram_mib` | `max_memory` |
| `unschedulable_pods.custom_instances_enabled` | Top-level in node_template |
| `spot_instances.enabled` | `spot` |
| `spot_instances.spot_backups.enabled` | `use_spot_fallbacks` |
| `spot_instances.spot_backups.spot_backup_restore_rate_seconds` | `fallback_restore_rate_seconds` |
| `spot_instances.spot_diversity_enabled` | `enable_spot_diversity` |
| `spot_instances.spot_diversity_price_increase_limit` | `spot_diversity_price_increase_limit_percent` |
| `spot_instances.spot_interruption_predictions.enabled` | `spot_interruption_predictions_enabled` |
| `spot_instances.spot_interruption_predictions.spot_interruption_predictions_type` | `spot_interruption_predictions_type` |

Migrating from 14.x.x to 15.x.x
-------------------------------

Version 15.0.0 introduces the ability to use the Cast AI umbrella Helm chart instead of the standalone Helm charts.
This behavior is controlled with the new `umbrella_enabled` variable. It is set to `false` by default and the umbrella
Helm chart can be enabled by setting it to `true`.

> [!CAUTION]
> You MUST migrate to the umbrella Helm chart while using the 15.x.x version of this module by following the
> instructions at https://github.com/castai/terraform-provider-castai/blob/master/docs/umbrella-migration/README.md

A future major release (potentially the next one) will drop the support for the standalone Helm releases and will make
the controlled migration impossible. If you want to move from 14.x.x or older to a version above 15.x.x, **you must
first move to 15.x.x and complete the migration** by following the instructions above!

Migrating from 17.x.x to 18.x.x
-------------------------------

Version 18.0.0 replaces the deprecated `castai_autoscaler` resource with `castai_autoscaler_policies` and `castai_evictor`. Autoscaler policies and Evictor settings now follow the provider V2 resources and are configured separately.

### Changed Fields

- `autoscaler_settings.is_scoped_mode` is renamed to `scoped_mode`
- `autoscaler_settings.node_templates_partial_matching_enabled` is moved to `autoscaler_settings.unschedulable_pods.partial_template_matching_enabled`
- `autoscaler_settings.node_downscaler.empty_nodes` is flattened to `empty_nodes_enabled` and `empty_nodes_delay`
- `autoscaler_settings.node_downscaler.evictor` is moved to the top-level `evictor_settings` variable
- `autoscaler_settings.node_downscaler.enabled` is removed; use `empty_nodes_enabled` instead

### Migration Example

**Old configuration (v17.x.x):**

```hcl
module "castai-eks-cluster" {
  source = "castai/eks-cluster/castai"

  autoscaler_settings = {
    enabled                                 = true
    is_scoped_mode                          = true
    node_templates_partial_matching_enabled = false

    unschedulable_pods = {
      enabled = true
    }

    cluster_limits = {
      enabled = true
      cpu = {
        min_cores = 1
        max_cores = 100
      }
    }

    node_downscaler = {
      enabled = true

      empty_nodes = {
        enabled       = true
        delay_seconds = 300
      }

      evictor = {
        enabled                   = true
        dry_run                   = false
        aggressive_mode           = false
        scoped_mode               = false
        cycle_interval            = "1m"
        node_grace_period_minutes = 5
      }
    }
  }
}
```

**New configuration (v18.x.x):**

```hcl
module "castai-eks-cluster" {
  source = "castai/eks-cluster/castai"

  autoscaler_settings = {
    enabled     = true
    scoped_mode = true

    unschedulable_pods = {
      enabled                            = true
      partial_template_matching_enabled = false
    }

    cluster_limits = {
      enabled = true
      cpu = {
        min_cores = 1
        max_cores = 100
      }
    }

    node_downscaler = {
      empty_nodes_enabled = true
      empty_nodes_delay   = "300s"
    }
  }

  evictor_settings = {
    enabled                   = true
    dry_run                   = false
    aggressive_mode           = false
    scoped_mode               = false
    cycle_interval            = "1m"
    node_grace_period_minutes = 5
  }
}
```

Evictor can also be configured independently without setting `autoscaler_settings`. Other autoscaler policy fields retain their previous structure.

### Field Mapping Reference

| Previous `autoscaler_settings` field | V2 configuration |
|--------------------------------------|------------------|
| `is_scoped_mode` | `autoscaler_settings.scoped_mode` |
| `node_templates_partial_matching_enabled` | `autoscaler_settings.unschedulable_pods.partial_template_matching_enabled` |
| `node_downscaler.empty_nodes.enabled` | `autoscaler_settings.node_downscaler.empty_nodes_enabled` |
| `node_downscaler.empty_nodes.delay_seconds` | `autoscaler_settings.node_downscaler.empty_nodes_delay` as a duration string, for example `"300s"` |
| `node_downscaler.evictor` | Top-level `evictor_settings`; nested Evictor field names remain unchanged |
| `node_downscaler.enabled` | No V2 equivalent; configure `empty_nodes_enabled` instead |

Migrating from 19.x.x to 20.x.x
-------------------------------

The module does not enable the Evictor by default. It cannot require `evictor_settings`, because the input is optional and defaults to `null`. You must make a conscious decision to enable the Evictor:

```hcl
evictor_settings = {
  enabled = true
}
```

If `evictor_settings` is `null` or `enabled` is unset, the module sets `evictorEnabled = false` and `replicaCount = 0`. The Evictor pod does not run. Existing installs that do not set `evictor_settings.enabled` now run the Evictor with 0 replicas.

In cast-managed mode, Terraform sets the initial chart values. The CAST AI console owns later chart changes.

In self-managed mode, Terraform manages the chart values and the version.

All optional policy fields of the [`castai_evictor`](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/evictor) resource are supported in `evictor_settings`.

`evictorEnabled` defaults to `false` when `evictor_settings` is null or `enabled` is unset. Set `evictor_settings.enabled = true` to allow evictions. When the evictor is disabled, the module sets `replicaCount = 0`.

Default node configuration
--------------------------

The default node configuration is only set when `set_default_node_configuration = true` (the default). It takes the value from `default_node_configuration` or `default_node_configuration_name`. Set `set_default_node_configuration = false` when the module should not create or set a default node configuration; both `default_node_configuration` and `default_node_configuration_name` must then be empty.

The resource moved to `castai_node_configuration_default.this[0]`; the `moved` block keeps existing state in place. If you set `set_default_node_configuration = false` on an existing installation that previously created the default node configuration, Terraform destroys that resource and removes the default configuration; check the plan before applying.

# Examples

Usage examples are located in [terraform provider repo](https://github.com/castai/terraform-provider-castai/tree/master/examples/eks)

### Generate docs

```shell
terraform-docs markdown table . --output-file README.md
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.23.0 |
| <a name="requirement_castai"></a> [castai](#requirement\_castai) | >= 9.30.0 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | >= 3.1.0 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.23.0 |
| <a name="provider_castai"></a> [castai](#provider\_castai) | >= 9.30.0 |
| <a name="provider_helm"></a> [helm](#provider\_helm) | >= 3.1.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.0 |

## Modules

| Name | Source | Version |
|------|--------|---------|
| <a name="module_castai_omni_cluster"></a> [castai\_omni\_cluster](#module\_castai\_omni\_cluster) | castai/omni-cluster/castai | ~> 2.5 |

## Resources

| Name | Type |
|------|------|
| [castai_autoscaler_policies.castai_autoscaler_policies](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/autoscaler_policies) | resource |
| [castai_eks_cluster.my_castai_cluster](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/eks_cluster) | resource |
| [castai_evictor.castai_evictor](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/evictor) | resource |
| [castai_node_configuration.this](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/node_configuration) | resource |
| [castai_node_configuration_default.this](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/node_configuration_default) | resource |
| [castai_node_template.this](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/node_template) | resource |
| [castai_workload_custom_metrics_data_source.this](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/workload_custom_metrics_data_source) | resource |
| [castai_workload_scaling_policy.this](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/workload_scaling_policy) | resource |
| [helm_release.castai_agent](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_ai_optimizer_proxy](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_ai_optimizer_proxy_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_cluster_controller](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_cluster_controller_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_egressd](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_egressd_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_evictor](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_evictor_ext](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_evictor_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_kvisor](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_kvisor_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_live](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_pod_mutator](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_pod_mutator_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_pod_pinner](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_pod_pinner_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_spot_handler](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_storage_autoscaler](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_storage_autoscaler_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_umbrella_cast_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_umbrella_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_workload_autoscaler](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_workload_autoscaler_exporter](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_workload_autoscaler_exporter_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.castai_workload_autoscaler_self_managed](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [null_resource.wait_for_cluster](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
| [aws_eks_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_cluster) | data source |
| [aws_vpc.eks_vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/vpc) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_agent_aws_access_key_id"></a> [agent\_aws\_access\_key\_id](#input\_agent\_aws\_access\_key\_id) | AWS access key for CAST AI agent to fetch instance details. | `string` | `""` | no |
| <a name="input_agent_aws_iam_service_account_role_arn"></a> [agent\_aws\_iam\_service\_account\_role\_arn](#input\_agent\_aws\_iam\_service\_account\_role\_arn) | Arn of the role to be used by CAST AI agent to fetch instance details. Only readonly AmazonEC2ReadOnlyAccess is needed. | `string` | `""` | no |
| <a name="input_agent_aws_secret_access_key"></a> [agent\_aws\_secret\_access\_key](#input\_agent\_aws\_secret\_access\_key) | AWS access key secret for CAST AI agent to fetch instance details. | `string` | `""` | no |
| <a name="input_agent_values"></a> [agent\_values](#input\_agent\_values) | List of YAML formatted string with agent values | `list(string)` | `[]` | no |
| <a name="input_agent_version"></a> [agent\_version](#input\_agent\_version) | Version of castai-agent helm chart. Default latest | `string` | `null` | no |
| <a name="input_ai_optimizer_values"></a> [ai\_optimizer\_values](#input\_ai\_optimizer\_values) | List of YAML formatted string with ai-optimizer values | `list(string)` | `[]` | no |
| <a name="input_ai_optimizer_version"></a> [ai\_optimizer\_version](#input\_ai\_optimizer\_version) | Version of castai-ai-optimizer helm chart. Default latest | `string` | `null` | no |
| <a name="input_api_url"></a> [api\_url](#input\_api\_url) | URL of alternative CAST AI API to be used during development or testing | `string` | `"https://api.cast.ai"` | no |
| <a name="input_autoscaler_settings"></a> [autoscaler\_settings](#input\_autoscaler\_settings) | Optional policy definitions mapped to the castai\_autoscaler\_policies resource | `any` | `null` | no |
| <a name="input_aws_account_id"></a> [aws\_account\_id](#input\_aws\_account\_id) | ID of AWS account the cluster is located in. | `string` | n/a | yes |
| <a name="input_aws_assume_role_arn"></a> [aws\_assume\_role\_arn](#input\_aws\_assume\_role\_arn) | Arn of the role to be used by CAST AI for IAM access | `string` | `null` | no |
| <a name="input_aws_cluster_name"></a> [aws\_cluster\_name](#input\_aws\_cluster\_name) | Name of the cluster to be connected to CAST AI. | `string` | n/a | yes |
| <a name="input_aws_cluster_region"></a> [aws\_cluster\_region](#input\_aws\_cluster\_region) | Region of the cluster to be connected to CAST AI. | `string` | n/a | yes |
| <a name="input_castai_api_token"></a> [castai\_api\_token](#input\_castai\_api\_token) | Optional CAST AI API token created in console.cast.ai API Access keys section. Used only when `wait_for_cluster_ready` is set to true | `string` | `""` | no |
| <a name="input_castai_components_labels"></a> [castai\_components\_labels](#input\_castai\_components\_labels) | Optional additional Kubernetes labels for CAST AI pods | `map(any)` | `{}` | no |
| <a name="input_castai_components_sets"></a> [castai\_components\_sets](#input\_castai\_components\_sets) | Optional additional 'set' configurations for every CAST AI Helm release. | `map(string)` | `{}` | no |
| <a name="input_castai_helm_repository"></a> [castai\_helm\_repository](#input\_castai\_helm\_repository) | Helm repository used when installing Cast AI Helm charts. Configurable to allow overriding the default with a different mirror. | `string` | `"https://castai.github.io/helm-charts"` | no |
| <a name="input_cluster_controller_values"></a> [cluster\_controller\_values](#input\_cluster\_controller\_values) | List of YAML formatted string with cluster-controller values | `list(string)` | `[]` | no |
| <a name="input_cluster_controller_version"></a> [cluster\_controller\_version](#input\_cluster\_controller\_version) | Version of castai-cluster-controller helm chart. Default latest | `string` | `null` | no |
| <a name="input_default_node_configuration"></a> [default\_node\_configuration](#input\_default\_node\_configuration) | ID of the default node configuration | `string` | `""` | no |
| <a name="input_default_node_configuration_name"></a> [default\_node\_configuration\_name](#input\_default\_node\_configuration\_name) | Name of the default node configuration | `string` | `""` | no |
| <a name="input_delete_nodes_on_disconnect"></a> [delete\_nodes\_on\_disconnect](#input\_delete\_nodes\_on\_disconnect) | Optionally delete Cast AI created nodes when the cluster is destroyed | `bool` | `false` | no |
| <a name="input_egressd_values"></a> [egressd\_values](#input\_egressd\_values) | List of YAML formatted string with egressd values | `list(string)` | `[]` | no |
| <a name="input_egressd_version"></a> [egressd\_version](#input\_egressd\_version) | Version of castai-egressd helm chart. Default latest | `string` | `null` | no |
| <a name="input_evictor_ext_values"></a> [evictor\_ext\_values](#input\_evictor\_ext\_values) | List of YAML formatted string with evictor-ext values | `list(string)` | `[]` | no |
| <a name="input_evictor_ext_version"></a> [evictor\_ext\_version](#input\_evictor\_ext\_version) | Version of castai-evictor-ext chart. Default latest | `string` | `null` | no |
| <a name="input_evictor_settings"></a> [evictor\_settings](#input\_evictor\_settings) | Optional Evictor configuration. Supports the optional policy fields of the castai\_evictor resource. Evictions stay disabled when this is null or enabled is unset. | `any` | `null` | no |
| <a name="input_evictor_values"></a> [evictor\_values](#input\_evictor\_values) | List of YAML formatted string with evictor values | `list(string)` | `[]` | no |
| <a name="input_evictor_version"></a> [evictor\_version](#input\_evictor\_version) | Version of castai-evictor chart. Default latest | `string` | `null` | no |
| <a name="input_grpc_url"></a> [grpc\_url](#input\_grpc\_url) | gRPC endpoint used by pod-pinner | `string` | `"grpc.cast.ai:443"` | no |
| <a name="input_install_ai_optimizer"></a> [install\_ai\_optimizer](#input\_install\_ai\_optimizer) | Optional flag for installation of AI Optimizer (https://docs.cast.ai/docs/getting-started-ai) | `bool` | `false` | no |
| <a name="input_install_egressd"></a> [install\_egressd](#input\_install\_egressd) | Optional flag for installation of Egressd (Network cost monitoring) (https://docs.cast.ai/docs/network-cost) | `bool` | `false` | no |
| <a name="input_install_helm_apps"></a> [install\_helm\_apps](#input\_install\_helm\_apps) | Optional flag to disable installation of all CAST AI Helm charts. When set to false, only the CAST AI cluster registration resources are created. | `bool` | `true` | no |
| <a name="input_install_live"></a> [install\_live](#input\_install\_live) | Optional flag for installation of CAST AI Live (https://docs.cast.ai/docs/clm-getting-started). Default is true | `bool` | `true` | no |
| <a name="input_install_live_cni"></a> [install\_live\_cni](#input\_install\_live\_cni) | Optional flag for installing CAST AI aws-vpc-cni fork for CAST AI Live. Default is true | `bool` | `true` | no |
| <a name="input_install_omni"></a> [install\_omni](#input\_install\_omni) | Optional flag for installation of Omni product | `bool` | `false` | no |
| <a name="input_install_pod_mutator"></a> [install\_pod\_mutator](#input\_install\_pod\_mutator) | Optional flag for installation of pod mutator | `bool` | `false` | no |
| <a name="input_install_security_agent"></a> [install\_security\_agent](#input\_install\_security\_agent) | Optional flag for installation of security agent (Kvisor - https://docs.cast.ai/docs/kvisor) | `bool` | `false` | no |
| <a name="input_install_storage_autoscaler"></a> [install\_storage\_autoscaler](#input\_install\_storage\_autoscaler) | Optional flag for installation of storage autoscaler (https://docs.cast.ai/docs/storage-introduction) | `bool` | `false` | no |
| <a name="input_install_workload_autoscaler"></a> [install\_workload\_autoscaler](#input\_install\_workload\_autoscaler) | Optional flag for installation of workload autoscaler (https://docs.cast.ai/docs/workload-autoscaling-configuration) | `bool` | `false` | no |
| <a name="input_install_workload_autoscaler_exporter"></a> [install\_workload\_autoscaler\_exporter](#input\_install\_workload\_autoscaler\_exporter) | Optional flag for installation of workload autoscaler exporter (custom metrics exporter) | `bool` | `false` | no |
| <a name="input_kvisor_controller_extra_args"></a> [kvisor\_controller\_extra\_args](#input\_kvisor\_controller\_extra\_args) | ⚠️ DEPRECATED: use kvisor\_values instead (see example: https://github.com/castai/terraform-provider-castai/tree/master/examples/eks/eks_cluster_with_security/castai.tf ). Extra arguments for the kvisor controller. Note: kvisor 2.x no longer accepts the image-scan-*, kube-bench-* and kube-linter-* flags. | `map(string)` | `{}` | no |
| <a name="input_kvisor_grpc_addr"></a> [kvisor\_grpc\_addr](#input\_kvisor\_grpc\_addr) | CAST AI Kvisor optimized GRPC API address | `string` | `"kvisor.prod-master.cast.ai:443"` | no |
| <a name="input_kvisor_values"></a> [kvisor\_values](#input\_kvisor\_values) | List of YAML formatted string with kvisor values, see example: https://github.com/castai/terraform-provider-castai/tree/master/examples/eks/eks_cluster_with_security/castai.tf | `list(string)` | `[]` | no |
| <a name="input_kvisor_version"></a> [kvisor\_version](#input\_kvisor\_version) | Version of kvisor chart. Default latest | `string` | `null` | no |
| <a name="input_kvisor_wait"></a> [kvisor\_wait](#input\_kvisor\_wait) | Wait for kvisor chart to finish release | `bool` | `true` | no |
| <a name="input_live_values"></a> [live\_values](#input\_live\_values) | List of YAML formatted string with castai-live values | `list(string)` | `[]` | no |
| <a name="input_live_version"></a> [live\_version](#input\_live\_version) | Version of castai-live helm chart. Default latest | `string` | `null` | no |
| <a name="input_node_configurations"></a> [node\_configurations](#input\_node\_configurations) | Map of EKS node configurations to create | `any` | `{}` | no |
| <a name="input_node_templates"></a> [node\_templates](#input\_node\_templates) | Map of node templates to create. Keys mirror the [castai\_node\_template](https://registry.terraform.io/providers/castai/castai/latest/docs/resources/node_template) resource attributes. | `any` | `{}` | no |
| <a name="input_omni_loadbalancer_provider"></a> [omni\_loadbalancer\_provider](#input\_omni\_loadbalancer\_provider) | LoadBalancer provider for Omni edge clusters control planes. This setting is used only for EKS clusters (accepted values are `nlb` and `external`). If null, defaults to the omni-cluster module default (`external` for EKS). | `string` | `null` | no |
| <a name="input_omni_reserved_subnet_cidrs"></a> [omni\_reserved\_subnet\_cidrs](#input\_omni\_reserved\_subnet\_cidrs) | List of reserved subnet CIDRs that should not be allocated by Liqo IPAM (e.g. VPC peering CIDRs) | `list(string)` | `[]` | no |
| <a name="input_omni_storage_provider"></a> [omni\_storage\_provider](#input\_omni\_storage\_provider) | Storage provider (storageclass) used by Omni edge clusters control planes (k0s etcd PVCs). If null, defaults to the omni-cluster module default (`gp3` for EKS). Override when your cluster uses a different storage class name. | `string` | `null` | no |
| <a name="input_organization_id"></a> [organization\_id](#input\_organization\_id) | DEPRECATED (required only for pod mutator v0.0.25 and older): CAST AI Organization ID | `string` | `""` | no |
| <a name="input_overwrite_existing_helm_releases"></a> [overwrite\_existing\_helm\_releases](#input\_overwrite\_existing\_helm\_releases) | Optional flag to enable upgrade\_install on all CAST AI Helm releases. When set to true, Helm will upgrade an existing release instead of failing with 'cannot re-use a name that is still in use'. Useful when Helm releases already exist in the cluster but are not tracked in Terraform state. | `bool` | `false` | no |
| <a name="input_pod_mutator_values"></a> [pod\_mutator\_values](#input\_pod\_mutator\_values) | List of YAML formatted string values for pod-mutator helm chart | `list(string)` | `[]` | no |
| <a name="input_pod_mutator_version"></a> [pod\_mutator\_version](#input\_pod\_mutator\_version) | Version of castai-pod-mutator helm chart. Default latest | `string` | `null` | no |
| <a name="input_pod_pinner_values"></a> [pod\_pinner\_values](#input\_pod\_pinner\_values) | List of YAML formatted string values for agent helm chart | `list(string)` | `[]` | no |
| <a name="input_pod_pinner_version"></a> [pod\_pinner\_version](#input\_pod\_pinner\_version) | Version of pod-pinner helm chart. Default latest | `string` | `null` | no |
| <a name="input_self_managed"></a> [self\_managed](#input\_self\_managed) | Whether CAST AI components' upgrades are managed by a customer; by default upgrades are managed CAST AI central system. WARNING: changing this after the module was created is not supported. | `bool` | `false` | no |
| <a name="input_set_default_node_configuration"></a> [set\_default\_node\_configuration](#input\_set\_default\_node\_configuration) | Set the default node configuration to what is provided via default\_node\_configuration or default\_node\_configuration\_name. Setting this to false on an existing installation removes the default node configuration. | `bool` | `true` | no |
| <a name="input_spot_handler_values"></a> [spot\_handler\_values](#input\_spot\_handler\_values) | List of YAML formatted string with spot-handler values | `list(string)` | `[]` | no |
| <a name="input_spot_handler_version"></a> [spot\_handler\_version](#input\_spot\_handler\_version) | Version of castai-spot-handler helm chart. Default latest | `string` | `null` | no |
| <a name="input_storage_autoscaler_values"></a> [storage\_autoscaler\_values](#input\_storage\_autoscaler\_values) | List of YAML formatted string values for castai-storage-autoscaler helm chart | `list(string)` | `[]` | no |
| <a name="input_storage_autoscaler_version"></a> [storage\_autoscaler\_version](#input\_storage\_autoscaler\_version) | Version of castai-storage-autoscaler helm chart. Default latest | `string` | `null` | no |
| <a name="input_umbrella_enabled"></a> [umbrella\_enabled](#input\_umbrella\_enabled) | Use Cast AI Umbrella Helm chart instead of standalone charts. See https://github.com/castai/terraform-provider-castai/tree/master/docs/umbrella-migration | `bool` | `false` | no |
| <a name="input_umbrella_version"></a> [umbrella\_version](#input\_umbrella\_version) | Version of Cast AI Umbrella Helm chart to use. If not specified, the latest version will be used. | `string` | `null` | no |
| <a name="input_wait_for_cluster_ready"></a> [wait\_for\_cluster\_ready](#input\_wait\_for\_cluster\_ready) | Wait for cluster to be ready before finishing the module execution, this option requires `castai_api_token` to be set | `bool` | `false` | no |
| <a name="input_workload_autoscaler_exporter_values"></a> [workload\_autoscaler\_exporter\_values](#input\_workload\_autoscaler\_exporter\_values) | List of YAML formatted string with workload-autoscaler-exporter values | `list(string)` | `[]` | no |
| <a name="input_workload_autoscaler_exporter_version"></a> [workload\_autoscaler\_exporter\_version](#input\_workload\_autoscaler\_exporter\_version) | Version of castai-workload-autoscaler-exporter helm chart. Default latest | `string` | `null` | no |
| <a name="input_workload_autoscaler_keep_crds"></a> [workload\_autoscaler\_keep\_crds](#input\_workload\_autoscaler\_keep\_crds) | Install workload-autoscaler Helm Release in "keep CRDs" mode, so even it it's uninstalled, its CRDs and CRs will be retained. Necessary during migrating to the Cast AI Umbrella Helm chart. | `bool` | `false` | no |
| <a name="input_workload_autoscaler_values"></a> [workload\_autoscaler\_values](#input\_workload\_autoscaler\_values) | List of YAML formatted string with cluster-workload-autoscaler values | `list(string)` | `[]` | no |
| <a name="input_workload_autoscaler_version"></a> [workload\_autoscaler\_version](#input\_workload\_autoscaler\_version) | Version of castai-workload-autoscaler helm chart. Default latest | `string` | `null` | no |
| <a name="input_workload_custom_metrics_data_sources"></a> [workload\_custom\_metrics\_data\_sources](#input\_workload\_custom\_metrics\_data\_sources) | Map of workload custom metrics data sources to create | `any` | `{}` | no |
| <a name="input_workload_scaling_policies"></a> [workload\_scaling\_policies](#input\_workload\_scaling\_policies) | Map of workload scaling policies to create (passed through to castai\_workload\_scaling\_policy).<br/><br/>Apply threshold:<br/>- Prefer cpu/memory.apply\_threshold\_strategy (e.g. { type = "DEFAULT\_ADAPTIVE" } for Dynamic).<br/>- Deprecated apply\_threshold is only set when apply\_threshold\_strategy is absent (default 0.1).<br/>- If both are supplied, strategy wins and apply\_threshold is omitted so older providers<br/>  that mark the fields as conflicting do not fail.<br/><br/>Min/max constraints:<br/>- Prefer cpu/memory.constraints for new configurations.<br/>- Each min/max strategy supports a single field — either constant<br/>  (number, MiB for memory / cores for CPU) or percentage\_of\_original<br/>  (number, percent of the original pod-spec request). Within a single<br/>  min or max strategy only one of constant / percentage\_of\_original may<br/>  be set.<br/>- Legacy cpu/memory.min and cpu/memory.max (plain numbers) are deprecated.<br/>- The module ensures only one style is passed through: if both legacy<br/>  min/max and constraints are supplied for the same resource (cpu or<br/>  memory), constraints takes precedence and the legacy min/max are<br/>  omitted so the provider does not reject the config.<br/><br/>Resource limits (console Automatic / Semi-automatic map to MULTIPLIER + flags):<br/>- limit.only\_if\_original\_exist (bool) — only set limits when the workload originally had them.<br/>- limit.only\_if\_original\_lower (bool) — only raise limits when original limits are lower than<br/>  requests × multiplier.<br/>- Both flags are optional booleans and may be combined; see provider docs for workload\_scaling\_policy.<br/><br/>JVM optimization:<br/>- jvm.auto\_instrument (bool) — when true, JMX exporter is automatically injected<br/>  into pods where a JVM runtime is detected.<br/>- jvm.memory.optimization (bool) — enables JVM heap-size optimization.<br/><br/>Scope (per-scope-value recommendations):<br/>- scope.preset (string) — scope preset, e.g. "SCOPE\_PRESET\_INSTANCE\_TYPE" (one recommendation group<br/>  per node instance type). Requires workload-autoscaler >= 1.11.0 and the scoped recommendations<br/>  feature to be enabled. | `any` | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_castai_node_configurations"></a> [castai\_node\_configurations](#output\_castai\_node\_configurations) | Map of node configurations ids by name |
| <a name="output_castai_node_templates"></a> [castai\_node\_templates](#output\_castai\_node\_templates) | Map of node template by name |
| <a name="output_cluster_id"></a> [cluster\_id](#output\_cluster\_id) | CAST AI cluster id, which can be used for accessing cluster data using API |
| <a name="output_organization_id"></a> [organization\_id](#output\_organization\_id) | CAST.AI organization id of the cluster |
<!-- END_TF_DOCS -->
