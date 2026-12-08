# conftest verify -p policies  (정책 단위 테스트)
package main

import rego.v1

rc(type, after) := {"address": sprintf("%s.t", [type]), "type": type, "change": {"actions": ["create"], "after": after}}

closed := {"allow_public": false}

open := {"allow_public": true}

test_igw_denied_when_closed if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_internet_gateway", {})]} with data.site as closed
}

test_igw_allowed_when_public if {
	count(deny) == 0 with input as {"resource_changes": [rc("aws_internet_gateway", {})]} with data.site as open
}

test_closed_is_default if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_eip", {})]}
}

test_private_nat_ok if {
	count(deny) == 0 with input as {"resource_changes": [rc("aws_nat_gateway", {"connectivity_type": "private"})]} with data.site as closed
}

test_public_nat_denied if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_nat_gateway", {"connectivity_type": "public"})]} with data.site as closed
}

test_internal_lb_ok if {
	count(deny) == 0 with input as {"resource_changes": [rc("aws_lb", {"internal": true})]} with data.site as closed
}

test_external_lb_denied if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_lb", {"internal": false})]} with data.site as closed
}

test_launch_template_public_ip_denied if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_launch_template", {"network_interfaces": [{"associate_public_ip_address": "true"}]})]} with data.site as closed
}

test_delete_not_checked if {
	count(deny) == 0 with input as {"resource_changes": [{"address": "a", "type": "aws_internet_gateway", "change": {"actions": ["delete"], "after": null}}]} with data.site as closed
}

test_ssh_world_denied_even_public if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_vpc_security_group_ingress_rule", {"cidr_ipv4": "0.0.0.0/0", "ip_protocol": "tcp", "from_port": 22, "to_port": 22})]} with data.site as open
}

test_https_world_ok if {
	count(deny) == 0 with input as {"resource_changes": [rc("aws_vpc_security_group_ingress_rule", {"cidr_ipv4": "0.0.0.0/0", "ip_protocol": "tcp", "from_port": 443, "to_port": 443})]} with data.site as open
}

test_ssh_internal_ok if {
	count(deny) == 0 with input as {"resource_changes": [rc("aws_vpc_security_group_ingress_rule", {"cidr_ipv4": "10.0.0.0/8", "ip_protocol": "tcp", "from_port": 22, "to_port": 22})]} with data.site as closed
}

test_legacy_rule_all_ports_denied if {
	count(deny) == 1 with input as {"resource_changes": [rc("aws_security_group_rule", {"type": "ingress", "cidr_blocks": ["0.0.0.0/0"], "protocol": "-1", "from_port": 0, "to_port": 0})]} with data.site as closed
}
