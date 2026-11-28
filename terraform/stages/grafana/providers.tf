terraform {
  required_providers {
    # official verified providers
    grafana = {
      source = "grafana/grafana"
    }
    # third-party providers
    sops = {
      source = "carlpett/sops"
    }
  }
}
