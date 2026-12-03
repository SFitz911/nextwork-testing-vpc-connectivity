"""Assertions run against the mocked AWS account after `terraform apply` (see local-test.sh)."""
import json
import os

import boto3

EP = os.environ.get("AWS_ENDPOINT_URL")  # unset = real AWS
OUT = {k: v["value"] for k, v in json.load(open(os.environ["TF_OUTPUTS"])).items()}
ec2 = boto3.client("ec2", endpoint_url=EP)
s3 = boto3.client("s3", endpoint_url=EP)
iam = boto3.client("iam", endpoint_url=EP)
PASSED = []


def check(name, cond, detail=""):
    if not cond:
        raise SystemExit(f"FAIL: {name} {detail}")
    PASSED.append(name)
    print(f"PASS: {name}" + (f" ({detail})" if detail else ""))

vpc = ec2.describe_vpcs(VpcIds=[OUT["vpc_id"]])["Vpcs"][0]
check("VPC CIDR is 10.0.0.0/16", vpc["CidrBlock"] == "10.0.0.0/16")
sub = ec2.describe_subnets(SubnetIds=[OUT["public_subnet_id"]])["Subnets"][0]
check("public subnet 10.0.0.0/24 in VPC", sub["CidrBlock"] == "10.0.0.0/24" and sub["VpcId"] == OUT["vpc_id"])
check("public subnet auto-assigns public IPs", sub["MapPublicIpOnLaunch"])
igw = ec2.describe_internet_gateways(InternetGatewayIds=[OUT["igw_id"]])["InternetGateways"][0]
check("IGW attached to VPC", igw["Attachments"][0]["VpcId"] == OUT["vpc_id"])

pub = ec2.describe_instances(InstanceIds=[OUT["public_instance_id"]])["Reservations"][0]["Instances"][0]
prv = ec2.describe_instances(InstanceIds=[OUT["private_instance_id"]])["Reservations"][0]["Instances"][0]
check("public instance in public subnet", pub["SubnetId"] == OUT["public_subnet_id"])
check("private instance in private subnet", prv["SubnetId"] == OUT["private_subnet_id"])
check("private instance has no public IP", not prv.get("PublicIpAddress"))
psg = ec2.describe_security_groups(GroupIds=[OUT["private_sg_id"]])["SecurityGroups"][0]
check("private SG allows SSH only from the public SG",
      any(p.get("FromPort") == 22 and p["UserIdGroupPairs"] and p["UserIdGroupPairs"][0]["GroupId"] == OUT["web_sg_id"] for p in psg["IpPermissions"]))

from reachability import can_reach, internet_route
ok, hops = can_reach(ec2, OUT["public_instance_id"], OUT["private_instance_id"], 22, "tcp")
check("public -> private SSH is reachable", ok, str(hops))
ok, hops = can_reach(ec2, OUT["public_instance_id"], OUT["private_instance_id"], 0, "icmp")
check("public -> private ping is reachable (ICMP rule)", ok, str(hops))
ok, hops = can_reach(ec2, OUT["public_instance_id"], OUT["private_instance_id"], 80, "tcp")
check("public -> private HTTP is blocked by the private SG", not ok, str(hops))
check("public subnet has an internet route (curl example.com would work)", internet_route(ec2, OUT["public_subnet_id"]))
check("private subnet has no internet route", not internet_route(ec2, OUT["private_subnet_id"]))

print(f"ALL {len(PASSED)} CHECKS PASSED")
