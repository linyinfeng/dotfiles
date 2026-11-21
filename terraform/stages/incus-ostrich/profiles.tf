moved {
  from = incus_profile.gpu
  to   = incus_profile.seat
}

# GIGABYTE B650I AX (rev. 1.0) + Ryzen 5 7500F USB controller / port map (verified):
# - 0000:11:00.0 (IOMMU group 27, Bus 6/7, B650 chipset): front-panel USB headers,
#   rear blue 5G Type-A, 2 rear black USB 2.0 ports, onboard BT (13d3:3586) and ITE RGB.
# - 0000:13:00.4 (IOMMU group 32, Bus 3/4, CPU USB 3.2): rear 5G Type-C (port 1)
#   and rear red 10G Type-A (port 2). Keep USB 3.0 SuperSpeed devices off this
#   controller: dynamically unbinding 1022:15b7 from host xhci_hcd with an active
#   USB 3.0 device attached hard-freezes the host (USB 2.0 devices such as the
#   Scarlett Solo 4th Gen survive repeated stop/start cycles cleanly).
# - 0000:14:00.0 (IOMMU group 34, Bus 5, CPU USB 2.0): the remaining rear black
#   USB 2.0 port (port 1). Kept on host: unbinding xhci_hcd / VFIO reset on this
#   AM5 controller (1022:15b8) hard-freezes the host.
# - 0000:13:00.3 (IOMMU group 31, Bus 1/2, CPU USB 3.2): no exposed physical ports
#   observed on this board (unused).

resource "incus_profile" "seat" {
  name        = "seat"
  description = "RTX 4060 and chipset USB controller (front panel, KVM, Bluetooth)"

  device {
    name = "gpu"
    type = "gpu"
    properties = {
      gputype = "physical"
      pci     = "0000:01:00.0"
    }
  }

  # B650 chipset USB 3.2 controller (IOMMU group 27): front-panel USB headers,
  # rear blue 5G Type-A, 2 rear black USB 2.0 ports (KVM keyboard/mouse, YubiKey)
  # and onboard Bluetooth.
  device {
    name = "usb"
    type = "pci"
    properties = {
      address = "0000:11:00.0"
    }
  }
}

resource "incus_profile" "audio" {
  name        = "audio"
  description = "Onboard audio, Scarlett Solo (CPU USB controller) and Keystation MIDI keyboard"

  # Motherboard HD Audio controller (IOMMU group 33).
  device {
    name = "onboard-audio"
    type = "pci"
    properties = {
      address = "0000:13:00.6"
    }
  }

  # CPU USB 3.2 xHCI controller (IOMMU group 32): rear 5G Type-C (Scarlett Solo
  # 4th Gen, USB 2.0). Avoid attaching USB 3.0 devices to the rear red 10G port.
  device {
    name = "usb"
    type = "pci"
    properties = {
      address = "0000:13:00.4"
    }
  }

  # M-Audio Keystation 61 MK3 plugged into the host-owned rear CPU black USB 2.0
  # port (0000:14:00.0).
  device {
    name = "midi"
    type = "usb"
    properties = {
      vendorid  = "0763"
      productid = "3109"
    }
  }
}
