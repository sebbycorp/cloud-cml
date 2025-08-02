#
# This file is part of Cisco Modeling Labs
# Copyright (c) 2019-2025, Cisco Systems, Inc.
# All rights reserved.
#

locals {
  num_computes = var.options.cfg.cluster.enable_cluster ? var.options.cfg.cluster.number_of_compute_nodes : 0
  compute_hostnames = [
    for i in range(1, local.num_computes + 1) :
    format("%s-%d", var.options.cfg.cluster.compute_hostname_prefix, i)
  ]

  # Late binding required as the token is only known within the module.
  vars = templatefile("${path.module}/../data/vars.sh", {
    cfg = merge(
      var.options.cfg,
      # Need to have this as it's referenced in the template
      { sas_token = "undefined" }
    )
    }
  )

  cml_config_controller = templatefile("${path.module}/../data/virl2-base-config.yml", {
    hostname      = var.options.cfg.common.controller_hostname,
    is_controller = true
    is_compute    = !var.options.cfg.cluster.enable_cluster || var.options.cfg.cluster.allow_vms_on_controller
    cfg = merge(
      var.options.cfg,
      # Need to have this as it's referenced in the template
      { sas_token = "undefined" }
    )
    }
  )

  cml_config_compute = [for compute_hostname in local.compute_hostnames : templatefile("${path.module}/../data/virl2-base-config.yml", {
    hostname      = compute_hostname,
    is_controller = false,
    is_compute    = true,
    cfg = merge(
      var.options.cfg,
      # Need to have this as it's referenced in the template
      { sas_token = "undefined" }
    )
    }
  )]

  cloud_config = templatefile("${path.module}/../data/cloud-config.txt", {
    vars          = local.vars
    cml_config    = local.cml_config_controller
    cfg           = var.options.cfg
    cml           = var.options.cml
    common        = var.options.common
    copyfile      = var.options.copyfile
    del           = var.options.del
    interface_fix = var.options.interface_fix
    license       = var.options.license
    extras        = var.options.extras
    hostname      = var.options.cfg.common.controller_hostname
    path          = path.module
  })

  cloud_config_compute = [for i in range(0, local.num_computes) : templatefile("${path.module}/../data/cloud-config.txt", {
    vars          = local.vars
    cml_config    = local.cml_config_compute[i]
    cfg           = var.options.cfg
    cml           = var.options.cml
    common        = var.options.common
    copyfile      = var.options.copyfile
    del           = var.options.del
    interface_fix = var.options.interface_fix
    license       = "empty"
    extras        = var.options.extras
    hostname      = local.compute_hostnames[i]
    path          = path.module
  })]

  # Use existing VPC/network if specified, otherwise create new one
  main_vpc = length(var.options.cfg.gcp.vpc_name) > 0 ? data.google_compute_network.selected[0] : google_compute_network.main_vpc[0]
  main_subnet = length(var.options.cfg.gcp.subnet_name) > 0 ? data.google_compute_subnetwork.selected[0] : google_compute_subnetwork.public_subnet[0]
}

# Data source for existing VPC if specified
data "google_compute_network" "selected" {
  name  = var.options.cfg.gcp.vpc_name
  count = length(var.options.cfg.gcp.vpc_name) > 0 ? 1 : 0
}

data "google_compute_subnetwork" "selected" {
  name   = var.options.cfg.gcp.subnet_name
  region = var.options.cfg.gcp.region
  count  = length(var.options.cfg.gcp.subnet_name) > 0 ? 1 : 0
}

# Create VPC if not using existing one
resource "google_compute_network" "main_vpc" {
  name                    = "cml-vpc-${var.options.rand_id}"
  auto_create_subnetworks = false
  count                   = length(var.options.cfg.gcp.vpc_name) > 0 ? 0 : 1
}

# Create public subnet for controller
resource "google_compute_subnetwork" "public_subnet" {
  name          = "cml-public-subnet-${var.options.rand_id}"
  ip_cidr_range = "10.0.0.0/24"
  region        = var.options.cfg.gcp.region
  network       = local.main_vpc.id
  count         = length(var.options.cfg.gcp.subnet_name) > 0 ? 0 : 1
}

# Create private subnet for compute nodes (similar to AWS NAT subnet)
resource "google_compute_subnetwork" "compute_subnet" {
  name          = "cml-compute-subnet-${var.options.rand_id}"
  ip_cidr_range = "10.0.1.0/24"
  region        = var.options.cfg.gcp.region
  network       = local.main_vpc.id
  count         = var.options.cfg.cluster.enable_cluster ? 1 : 0
}

# Create cluster subnet for IPv6 multicast (similar to AWS cluster subnet)
resource "google_compute_subnetwork" "cluster_subnet" {
  name          = "cml-cluster-subnet-${var.options.rand_id}"
  ip_cidr_range = "10.0.255.0/24"
  region        = var.options.cfg.gcp.region
  network       = local.main_vpc.id
  count         = var.options.cfg.cluster.enable_cluster ? 1 : 0
}

# Firewall rules for CML access (equivalent to AWS security groups)
resource "google_compute_firewall" "cml_firewall" {
  name    = "cml-firewall-${var.options.rand_id}"
  network = local.main_vpc.name

  allow {
    protocol = "tcp"
    ports    = ["22", "80", "443", "1122", "9090"]
  }

  dynamic "allow" {
    for_each = var.options.cfg.common.enable_patty ? [1] : []
    content {
      protocol = "tcp"
      ports    = ["2000-7999"]
    }
  }

  dynamic "allow" {
    for_each = var.options.cfg.common.enable_patty ? [1] : []
    content {
      protocol = "udp"
      ports    = ["2000-7999"]
    }
  }

  source_ranges = concat(
    var.options.cfg.common.allowed_ipv4_subnets_cml2,
    var.options.cfg.common.allowed_ipv4_subnets_mgmt
  )

  target_tags = ["cml-controller", "cml-compute"]
}

# Firewall rule for cluster communication
resource "google_compute_firewall" "cluster_firewall" {
  name    = "cml-cluster-firewall-${var.options.rand_id}"
  network = local.main_vpc.name
  count   = var.options.cfg.cluster.enable_cluster ? 1 : 0

  allow {
    protocol = "all"
  }

  source_tags = ["cml-controller", "cml-compute"]
  target_tags = ["cml-controller", "cml-compute"]
}

# Cloud NAT for compute nodes (equivalent to AWS NAT Gateway)
resource "google_compute_router" "router" {
  name    = "cml-router-${var.options.rand_id}"
  region  = var.options.cfg.gcp.region
  network = local.main_vpc.id
  count   = var.options.cfg.cluster.enable_cluster ? 1 : 0
}

resource "google_compute_router_nat" "nat" {
  name                               = "cml-nat-${var.options.rand_id}"
  router                             = google_compute_router.router[0].name
  region                             = var.options.cfg.gcp.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"
  count                              = var.options.cfg.cluster.enable_cluster ? 1 : 0

  subnetwork {
    name                    = google_compute_subnetwork.compute_subnet[0].id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

# Get latest Ubuntu 24.04 LTS image
data "google_compute_image" "ubuntu" {
  family  = "ubuntu-2404-lts"
  project = "ubuntu-os-cloud"
}

# Controller instance
resource "google_compute_instance" "cml_controller" {
  name         = "cml-controller-${var.options.rand_id}"
  machine_type = var.options.cfg.gcp.machine_type
  zone         = var.options.cfg.gcp.zone
  tags         = ["cml-controller"]

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
      size  = var.options.cfg.common.disk_size
      type  = "pd-ssd"
    }
    kms_key_self_link = var.options.cfg.gcp.enable_disk_encryption ? google_kms_crypto_key.disk_key[0].id : null
  }

  network_interface {
    subnetwork = local.main_subnet.id
    access_config {
      # Ephemeral public IP
    }
  }

  dynamic "network_interface" {
    for_each = var.options.cfg.cluster.enable_cluster ? [1] : []
    content {
      subnetwork = google_compute_subnetwork.cluster_subnet[0].id
    }
  }

  metadata = {
    ssh-keys  = "${var.options.cfg.common.key_name}:${file("~/.ssh/${var.options.cfg.common.key_name}.pub")}"
    user-data = data.cloudinit_config.cml_controller.rendered
  }

  scheduling {
    preemptible = var.options.cfg.gcp.preemptible_instances.use_preemptible_for_controller
  }

  service_account {
    scopes = ["cloud-platform"]
  }
}

# Compute instances
resource "google_compute_instance" "cml_compute" {
  count        = local.num_computes
  name         = "cml-compute-${count.index + 1}-${var.options.rand_id}"
  machine_type = var.options.cfg.gcp.machine_type_compute
  zone         = var.options.cfg.gcp.zone
  tags         = ["cml-compute"]

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
      size  = var.options.cfg.cluster.compute_disk_size
      type  = "pd-ssd"
    }
    kms_key_self_link = var.options.cfg.gcp.enable_disk_encryption ? google_kms_crypto_key.disk_key[0].id : null
  }

  network_interface {
    subnetwork = google_compute_subnetwork.compute_subnet[0].id
  }

  network_interface {
    subnetwork = google_compute_subnetwork.cluster_subnet[0].id
  }

  metadata = {
    ssh-keys  = "${var.options.cfg.common.key_name}:${file("~/.ssh/${var.options.cfg.common.key_name}.pub")}"
    user-data = data.cloudinit_config.cml_compute[count.index].rendered
  }

  scheduling {
    preemptible = var.options.cfg.gcp.preemptible_instances.use_preemptible_for_computes
  }

  service_account {
    scopes = ["cloud-platform"]
  }

  depends_on = [google_compute_instance.cml_controller]
}

# KMS key for disk encryption (optional)
resource "google_kms_key_ring" "key_ring" {
  name     = "cml-key-ring-${var.options.rand_id}"
  location = var.options.cfg.gcp.region
  count    = var.options.cfg.gcp.enable_disk_encryption ? 1 : 0
}

resource "google_kms_crypto_key" "disk_key" {
  name            = "cml-disk-key-${var.options.rand_id}"
  key_ring        = google_kms_key_ring.key_ring[0].id
  rotation_period = "7776000s" # 90 days
  count           = var.options.cfg.gcp.enable_disk_encryption ? 1 : 0
}

# Cloud-init configuration
data "cloudinit_config" "cml_controller" {
  gzip          = true
  base64_encode = true

  part {
    filename     = "cloud-config.yaml"
    content_type = "text/cloud-config"
    content      = local.cloud_config
  }
}

data "cloudinit_config" "cml_compute" {
  count         = local.num_computes
  gzip          = true
  base64_encode = true

  part {
    filename     = "cloud-config.yaml"
    content_type = "text/cloud-config"
    content      = local.cloud_config_compute[count.index]
  }
}