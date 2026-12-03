#!/usr/bin/env python3
"""Tiny VPC reachability analyzer: evaluates route tables, NACLs and security groups (read from the
mocked or real AWS account) to answer "can traffic from A reach B on port P?", the questions the
guide answers by running ping/ssh/curl from the instances."""
import sys

import boto3


def nacl_allows(ec2, subnet_id, cidr_match, port, proto, egress):
    acl = ec2.describe_network_acls(Filters=[{"Name": "association.subnet-id", "Values": [subnet_id]}])["NetworkAcls"][0]
    for e in sorted((e for e in acl["Entries"] if e["Egress"] == egress), key=lambda e: e["RuleNumber"]):
        if not cidr_match(e["CidrBlock"]):
            continue
        if e["Protocol"] not in ("-1", proto):
            continue
        pr = e.get("PortRange")
        if pr and e["Protocol"] not in ("-1", "1") and not (pr["From"] <= port <= pr["To"]):
            continue
        return e["RuleAction"] == "allow"
    return False


def in_cidr(ip, cidr):
    import ipaddress
    return ipaddress.ip_address(ip) in ipaddress.ip_network(cidr)


def sg_allows(ec2, dst_sg_ids, src_sg_ids, src_ip, port, proto):
    for sg in ec2.describe_security_groups(GroupIds=dst_sg_ids)["SecurityGroups"]:
        for p in sg["IpPermissions"]:
            if p["IpProtocol"] not in ("-1", proto):
                continue
            if p["IpProtocol"] != "-1" and proto != "icmp" and not (p.get("FromPort", 0) <= port <= p.get("ToPort", 65535)):
                continue
            if any(in_cidr(src_ip, r["CidrIp"]) for r in p.get("IpRanges", [])):
                return True
            if any(g["GroupId"] in src_sg_ids for g in p.get("UserIdGroupPairs", [])):
                return True
    return False


def can_reach(ec2, src_id, dst_id, port, proto="tcp"):
    src = ec2.describe_instances(InstanceIds=[src_id])["Reservations"][0]["Instances"][0]
    dst = ec2.describe_instances(InstanceIds=[dst_id])["Reservations"][0]["Instances"][0]
    sip, dip = src["PrivateIpAddress"], dst["PrivateIpAddress"]
    src_sgs = [g["GroupId"] for g in src["SecurityGroups"]]
    dst_sgs = [g["GroupId"] for g in dst["SecurityGroups"]]
    hops = {
        "src NACL egress": nacl_allows(ec2, src["SubnetId"], lambda c: in_cidr(dip, c), port, proto_num(proto), True),
        "dst NACL ingress": nacl_allows(ec2, dst["SubnetId"], lambda c: in_cidr(sip, c), port, proto_num(proto), False),
        "dst security group": sg_allows(ec2, dst_sgs, src_sgs, sip, port, proto),
    }
    return all(hops.values()), hops


def internet_route(ec2, subnet_id):
    rt = ec2.describe_route_tables(Filters=[{"Name": "association.subnet-id", "Values": [subnet_id]}])["RouteTables"]
    return any(r.get("DestinationCidrBlock") == "0.0.0.0/0" and str(r.get("GatewayId", "")).startswith("igw-") for t in rt for r in t["Routes"])


def proto_num(p):
    return {"tcp": "6", "udp": "17", "icmp": "1"}.get(p, p)


if __name__ == "__main__":
    ec2 = boto3.client("ec2")
    ok, hops = can_reach(ec2, sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4] if len(sys.argv) > 4 else "tcp")
    print("REACHABLE" if ok else "BLOCKED", hops)
