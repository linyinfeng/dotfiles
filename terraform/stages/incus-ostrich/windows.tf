resource "incus_storage_volume" "windows_steam" {
  name         = "windows-steam"
  description  = "Steam library disk for the Windows VM"
  pool         = "local"
  content_type = "block"

  config = {
    size = "256GiB"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "incus_instance" "windows" {
  name = "windows"
  type = "virtual-machine"
  # Bootstrap once with maintain windows image --import-to ostrich-mtls.
  # Keep the installed Windows disk independent of future image rebuilds.
  image = "windows-initial"
  profiles = [
    incus_profile.seat.name,
  ]
  running = false

  config = {
    # Pin to 5 full SMT cores (0-4 and their siblings 6-10) on the 6-core/12-thread
    # Ryzen 5 7500F (Core 0..5 -> 0/6, 1/7, 2/8, 3/9, 4/10, 5/11), leaving Core 5
    # (threads 5, 11) untouched by Windows for IncusOS and nixos real-time audio.
    "limits.cpu"    = "0-4,6-10"
    "limits.memory" = "16GiB"
    # Back guest RAM with 2 MiB persistent hugepages (8192 pages on the host) to
    # eliminate AMD NPT 4 KiB nested page-walk overhead and keep VFIO-pinned
    # memory out of the host normal compaction pool.
    "limits.memory.hugepages" = "true"
    # Repeat Incus default -cpu flags (host,hv_passthrough,topoext,migratable=no,+invtsc)
    # and add host-cache-info=on so Windows sees the real Zen 4 L1/L2/L3 cache topology
    # instead of overriding Incus Hyper-V enlightenments and TSC flags.
    "raw.qemu"            = "-cpu host,hv_passthrough,topoext,migratable=no,+invtsc,host-cache-info=on"
    "boot.autostart"      = "false"
    "security.secureboot" = "true"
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
    name = "steam"
    type = "disk"
    properties = {
      pool     = incus_storage_volume.windows_steam.pool
      source   = incus_storage_volume.windows_steam.name
      "io.bus" = "virtio-scsi"
    }
  }

  device {
    name = "eth0"
    type = "nic"
    properties = {
      name           = "eth0"
      network        = incus_network.incusbr0.name
      "ipv4.address" = local.vm_subnet.windows
    }
  }

  device {
    name = "agent"
    type = "disk"
    properties = {
      source = "agent:config"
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
