#
# This file is part of Cisco Modeling Labs
# Copyright (c) 2019-2025, Cisco Systems, Inc.
# All rights reserved.
#

variable "options" {
  description = "Options from parent module containing configuration and templates"
  type = object({
    cfg = any
    cml = string
    common = string
    copyfile = string
    del = string
    interface_fix = string
    license = string
    extras = string
    rand_id = string
  })
}

variable "gcp_project_id" {
  type        = string
  description = "GCP project ID"
}

variable "gcp_credentials_file" {
  type        = string
  description = "Path to GCP service account credentials file"
  default     = ""
}