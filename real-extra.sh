#!/usr/bin/env bash
# Real-AWS evidence for Part 5: the guide's live connectivity tests, run over SSH
# (EC2 Instance Connect with a throwaway key; no key pairs are created in AWS).
set -u
source "$(dirname "$0")/eic.sh"
OUT=$TF_OUTPUTS; PUB=$(jq -r .public_instance_id.value $OUT); PRV=$(jq -r .private_instance_id.value $OUT)
PRVIP=$(_privip $PRV)
wait_ssh $PUB || exit 1
echo "--- 1) SSH into the public server, ping the private server ($PRVIP)"
eic_ssh $PUB "hostname; ping -c 3 -W 2 $PRVIP | tail -2"
echo "--- 2) public server -> internet (curl example.com)"
eic_ssh $PUB 'curl -s -o /dev/null -w "HTTP %{http_code} from example.com\n" --max-time 10 https://example.com'
echo "--- 3) SSH into the private server through the public one (private SG allows 22 only from the public SG)"
eic_ssh_via $PUB $PRV 'echo "hello from $(hostname) (private subnet)"; echo "private -> internet:"; curl -s -o /dev/null -w "HTTP %{http_code}\n" --max-time 8 https://example.com || echo "no internet route (expected: private subnet has no 0.0.0.0/0 route)"'
echo "--- 4) HTTP from public -> private should be blocked by the private SG"
eic_ssh $PUB "curl -s -o /dev/null --max-time 5 http://$PRVIP/ && echo reachable || echo 'blocked/timeout (expected)'"
