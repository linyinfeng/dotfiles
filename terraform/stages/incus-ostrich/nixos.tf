resource "incus_instance" "nixos" {
  name = "nixos"
  type = "virtual-machine"
  # Manually import the initial image with this alias before the first apply.
  # Subsequent NixOS deployments update the guest in place.
  image    = "ostrich-initial"
  profiles = []
  # Keep creation stopped; subsequent power changes are operational actions.
  running = false

  config = {
    # Pin to physical Core 5 (threads 5, 11 on the 6-core/12-thread Ryzen 5 7500F)
    # to isolate nixos audio and services from windows (threads 0-4, 6-10).
    "limits.cpu" = "5,11"
    # VFIO PCI passthrough pins the full guest RAM allocation; nixos uses ~2.3 GiB
    # in practice, so 6 GiB frees 2 GiB on the 32 GiB host for IncusOS and ZFS ARC.
    "limits.memory"       = "6GiB"
    "boot.autostart"      = "true"
    "security.secureboot" = "false"
  }

  device {
    name = "root"
    type = "disk"
    properties = {
      path     = "/"
      pool     = "local"
      size     = "256GiB"
      "io.bus" = "virtio-blk"
    }
  }

  device {
    name = "eth0"
    type = "nic"
    properties = {
      name           = "eth0"
      network        = incus_network.incusbr0.name
      "ipv4.address" = local.vm_subnet.nixos
    }
  }

  device {
    name       = "tpm"
    type       = "tpm"
    properties = {}
  }

  lifecycle {
    prevent_destroy = true
    # Power and shared device profiles are switched manually after creation.
    ignore_changes = [image, profiles, running]
  }
}
