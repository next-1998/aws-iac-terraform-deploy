# 폐쇄망 정책 (conftest, terraform plan JSON)
#   사이트 값: config/<사이트>/policy.json → data.site.allow_public (없으면 false = 폐쇄망)
#   폐쇄망이면 인터넷 경로를 만드는 리소스를 막습니다. 01-network enable_public = true 사이트는 allow_public = true
package main

import rego.v1

allow_public if data.site.allow_public == true

# 만들거나 바꾸는 리소스 (지우는 것은 검사하지 않음)
changes contains rc if {
	some rc in input.resource_changes
	some a in rc.change.actions
	a in {"create", "update"}
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_internet_gateway"
	msg := sprintf("%s: 폐쇄망에서는 인터넷 게이트웨이를 만들 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_nat_gateway"
	object.get(rc.change.after, "connectivity_type", "public") != "private"
	msg := sprintf("%s: 폐쇄망에서는 public NAT 게이트웨이를 만들 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_eip"
	msg := sprintf("%s: 폐쇄망에서는 탄력적 IP(EIP)를 만들 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type in {"aws_lb", "aws_alb"}
	rc.change.after.internal == false
	msg := sprintf("%s: 폐쇄망에서는 인터넷용(internal = false) 로드밸런서를 만들 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_instance"
	rc.change.after.associate_public_ip_address == true
	msg := sprintf("%s: 폐쇄망에서는 서버에 public IP를 붙일 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_launch_template"
	some ni in object.get(rc.change.after, "network_interfaces", [])
	ni.associate_public_ip_address == "true"
	msg := sprintf("%s: 폐쇄망에서는 시작 템플릿에 public IP를 켤 수 없습니다", [rc.address])
}

deny contains msg if {
	not allow_public
	some rc in changes
	rc.type == "aws_subnet"
	rc.change.after.map_public_ip_on_launch == true
	msg := sprintf("%s: 폐쇄망에서는 서브넷 public IP 자동 할당을 켤 수 없습니다", [rc.address])
}

# 사이트와 상관없이: 관리 포트(SSH 22, RDP 3389)를 전체 인터넷(0.0.0.0/0, ::/0)에 열지 않음
admin_ports := {22, 3389}

open_cidr(c) if c in {"0.0.0.0/0", "::/0"}

port_in(from, to) if {
	some p in admin_ports
	from <= p
	p <= to
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_vpc_security_group_ingress_rule"
	after := rc.change.after
	open_cidr(object.get(after, "cidr_ipv4", "")) # IPv4
	after.ip_protocol in {"tcp", "-1", "6"}
	admin_rule_ports(after)
	msg := sprintf("%s: 관리 포트(22·3389)를 0.0.0.0/0에 열 수 없습니다", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_vpc_security_group_ingress_rule"
	after := rc.change.after
	open_cidr(object.get(after, "cidr_ipv6", "")) # IPv6
	after.ip_protocol in {"tcp", "-1", "6"}
	admin_rule_ports(after)
	msg := sprintf("%s: 관리 포트(22·3389)를 ::/0에 열 수 없습니다", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_security_group_rule"
	after := rc.change.after
	after.type == "ingress"
	some c in array.concat(object.get(after, "cidr_blocks", []), object.get(after, "ipv6_cidr_blocks", []))
	open_cidr(c)
	after.protocol in {"tcp", "-1", "6"}
	admin_rule_ports(after)
	msg := sprintf("%s: 관리 포트(22·3389)를 %s에 열 수 없습니다", [rc.address, c])
}

admin_rule_ports(after) if after.ip_protocol == "-1"

admin_rule_ports(after) if after.protocol == "-1"

admin_rule_ports(after) if port_in(after.from_port, after.to_port)
