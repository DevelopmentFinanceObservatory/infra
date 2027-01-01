# consumer-psc-network

A consumer's private network path to the shared Cloud SQL instance (`dfo-dev/platform`). The instance binds to no VPC. It publishes a Private Service Connect service attachment, and each consumer builds its own path to it: a dedicated VPC, a regional subnet, a reserved internal address, a forwarding rule targeting the attachment, and a private DNS zone answering for the instance's PSC name.

## No Cloud NAT, no firewall rules

Nothing else runs in this VPC. The only egress it carries is the consumer's Cloud Run workloads reaching the PSC endpoint, private-ranges traffic that never needs a NAT gateway and its standing charge, and nothing listens here for a firewall rule to guard. `private_ip_google_access` is set on the subnet, but it has no effect on Google API calls: under the `PRIVATE_RANGES_ONLY` egress of the `cloud-run-service` module (see that module's README), only RFC 1918 destinations are routed onto this VPC, and Google's API ranges are public IPs, so those calls take the service's normal public path.

## Both ends have to agree

The forwarding rule alone grants nothing. The instance's `allowed_consumer_projects` has to name the consumer's project too, or the endpoint sits there with no path through. See the platform stack's README for that side.

## DNS

The Cloud SQL connectors resolve the instance's PSC DNS name (its `dns_name` attribute, e.g. `bbd723248b19.3niso0mm9bket.northamerica-northeast1.sql.goog`) rather than accepting an IP directly. This module answers for it with a hand-built private zone that holds one apex A record, pointing at the consumer's own PSC endpoint address.

Each consumer gets its own zone because a private zone answers identically on every network it is attached to, and each consumer has its own endpoint address.

Google is previewing its own automation for this (hashicorp/terraform-provider-google#27774), a zone Cloud SQL manages per instance. It is Preview-only and the Terraform provider does not support it. Once that lands, retiring this module's zone becomes mandatory. Cloud DNS resolves the longest matching suffix, and this module's zone, naming the instance's exact PSC name, would shadow the automation's answer.

## Subnet ranges

Each consumer gets its own `/24`, so two ranges in one environment can never collide even if these VPCs are peered later. `dfo-v2` has its own `/16`. `dfo-prod` runs the same stack files as `dfo-dev` and so has the same ranges, so do not peer a dev VPC with a prod one.

| Environment | Block           | Consumer                                 | Subnet          |
| ----------- | --------------- | ---------------------------------------- | --------------- |
| `dfo-dev`   | `10.100.0.0/16` | `website`                                | `10.100.1.0/24` |
| `dfo-dev`   | `10.100.0.0/16` | `dcp` (reserved, no longer instantiated) | `10.100.2.0/24` |
| `dfo-dev`   | `10.100.0.0/16` | `apis`                                   | `10.100.3.0/24` |
| `dfo-dev`   | `10.100.0.0/16` | `ai`                                     | `10.100.4.0/24` |
| `dfo-v2`    | `10.101.0.0/16` | `apis`                                   | `10.101.3.0/24` |
| `dfo-v2`    | `10.101.0.0/16` | `website`                                | `10.101.1.0/24` |

A future environment takes the next `/16` (`10.102.0.0/16`, and so on). Add a row here whenever a new consumer or environment is wired up. In `dfo-v2` the `ai` service has no row: it sends its egress onto the `apis` subnet and uses that endpoint (`infra/dfo-v2/ai/network.tf`). `10.100.2.0/24` stays reserved for `dcp` even though nothing instantiates it there, so the range is never reissued to a different consumer.

## No `prevent_destroy`

Pre-release, none of this module's resources carry `prevent_destroy`: recreating a VPC, subnet, reserved address, or DNS zone costs nothing, and the block would obstruct iteration. `scripts/check-destroys.sh` covers the network, subnetwork, address, DNS zone, and DNS record set types instead, so an unintended teardown still fails CI unless the PR carries the `allow-destroy` label. Renaming a DNS zone's `name` or `dns_name` replaces the zone and its record set, and needs the same label. Restore `prevent_destroy` at launch.

## Why a module

Every consumer needs the same resources, varying only names, the subnet range, and the target project, so `apis`, `website`, and `ai` stay identical in shape.
