#
# This file is part of Cisco Modeling Labs
# Copyright (c) 2019-2025, Cisco Systems, Inc.
# All rights reserved.
#

terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">=4.84.0"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = ">=2.3.3"
    }
  }
  required_version = ">= 1.1.0"
}

provider "google" {
  credentials = var.gcp_credentials_file != "notset" ? file(var.gcp_credentials_file) : null
  project     = var.cfg.gcp.project_id
  region      = var.cfg.gcp.region
}

module "gcp" {
  source               = "./gcp"
  count                = var.cfg.target == "gcp" ? 1 : 0
  options              = local.options
  gcp_project_id       = var.gcp_project_id
  gcp_credentials_file = var.gcp_credentials_file
}