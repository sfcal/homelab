vms = {
  networking = {
    name           = "networking"
    description    = "Networking (DNS, Reverse Proxy, Tailscale)"
    proxmox_node   = "proxmox"
    vmid           = 1000
    template_name  = "ubuntu-server-wil-base"
    ip_address     = "10.2.20.53"
    gateway        = "10.2.20.1"
    nameserver     = "10.2.20.1"
    cores          = 2
    memory         = 6144
    disk_size      = "50G"
    storage_pool   = "local-lvm"
    network_bridge = "vmbr0"
    tags           = "infrastructure"
    ssh_user       = "sfcal"
  }

  monitoring_server = {
    name           = "monitoring"
    description    = "Monitoring Server"
    proxmox_node   = "proxmox"
    vmid           = 1107
    template_name  = "ubuntu-server-wil-base"
    ip_address     = "10.2.20.30"
    gateway        = "10.2.20.1"
    nameserver     = "10.2.20.53"
    cores          = 1
    memory         = 8192
    disk_size      = "50G"
    storage_pool   = "local-lvm"
    network_bridge = "vmbr0"
    tags           = "infrastructure"
    ssh_user       = "sfcal"
  }

  ca_server = {
    name           = "ca"
    description    = "Certificate Authority (Step-CA)"
    proxmox_node   = "proxmox"
    vmid           = 1003
    template_name  = "ubuntu-server-wil-base"
    ip_address     = "10.2.20.9"
    gateway        = "10.2.20.1"
    nameserver     = "10.2.20.53"
    cores          = 1
    memory         = 4096
    disk_size      = "20G"
    storage_pool   = "local-lvm"
    network_bridge = "vmbr0"
    tags           = "infrastructure"
    ssh_user       = "sfcal"
  }

  netboot_server = {
    name           = "netboot"
    description    = "Netboot (netboot.xyz PXE re-imaging)"
    proxmox_node   = "proxmox"
    vmid           = 1006
    template_name  = "ubuntu-server-wil-base"
    ip_address     = "10.2.20.60"
    gateway        = "10.2.20.1"
    nameserver     = "10.2.20.53"
    cores          = 1
    memory         = 2048
    disk_size      = "32G"
    storage_pool   = "local-lvm"
    network_bridge = "vmbr0"
    tags           = "infrastructure"
    ssh_user       = "sfcal"
  }

  media_server = {
    name           = "media-server"
    description    = "Media Server"
    proxmox_node   = "proxmox"
    vmid           = 1005
    template_name  = "ubuntu-server-wil-base"
    ip_address     = "10.2.20.5"
    gateway        = "10.2.20.1"
    nameserver     = "10.2.20.53"
    cores          = 4
    memory         = 24576
    disk_size      = "512G"
    storage_pool   = "local-lvm"
    network_bridge = "vmbr0"
    tags           = "application"
    ssh_user       = "sfcal"
    # No bios = "ovmf": wil's template has no EFI partition. The VF needs q35 only.
    machine     = "q35"
    pci_mapping = "b50-vf1"
    # A second NIC (net1 on vmbr1, the 10 GbE storage VLAN; 10.2.10.6 in the
    # guest) was added by hand: docs/infrastructure/proxmox.md, "The two hosts".
  }
}
