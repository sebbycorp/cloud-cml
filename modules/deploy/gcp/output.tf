#
# This file is part of Cisco Modeling Labs
# Copyright (c) 2019-2025, Cisco Systems, Inc.
# All rights reserved.
#

output "public_ip" {
  value = google_compute_instance.cml_controller.network_interface[0].access_config[0].nat_ip
}

output "controller_instance_id" {
  value = google_compute_instance.cml_controller.id
}

output "compute_instance_ids" {
  value = google_compute_instance.cml_compute[*].id
}