# Move to the environment-first layout

This runbook moves the live state from `terraform/environments/` to `terraform/shared/` and `terraform/prod/` without changing or recreating anything. Every plan must show `0 to add, 0 to change, 0 to destroy`, apart from the one expected failure in step 5. If a plan shows anything else, stop and don't merge.

## What moves

| Stack | Workspace | Change |
| --- | --- | --- |
| `shared/tailscale` | `global-tailscale` | Moved from `environments/global/tailscale` |
| `shared/cloudflare` | `global-cloudflare` | Moved from `environments/global/cloudflare` |
| `prod/cloudflare` | `prod-cloudflare` | Moved, and gives the Pages project, its domains and records, and the Pages deploy token to `prod/apps/renderverse/cloudflare` |
| `prod/apps/renderverse/cloudflare` | `prod-apps-renderverse-cloudflare` | New. Imports what `prod/cloudflare` gives up |
| `prod/apps/renderverse/bytebase` | `prod-bytebase` | Moved from `environments/prod/bytebase` |
| `prod/aws/network` | `prod-aws-network` | New. Imports the security group from `prod-aws` |
| `prod/aws/ec2` | `prod-aws` | Moved from `environments/prod/aws`, gives up its network |
| `prod/gcp/network` | `prod-gcp-network` | New. Imports the VPC and subnet from `prod-gcp` |
| `prod/gcp/gce` | `prod-gcp` | Moved from `environments/prod/gcp`, gives up its network |
| `prod/tencent/network` | `prod-tencent-network` | New. Imports the firewall template from `prod-tencent` |
| `prod/tencent/lighthouse` | `prod-tencent` | Moved from `environments/prod/tencent`, gives up its network |
| `prod/contabo/vps` | `prod-contabo` | Moved from `environments/prod/contabo` |

A stack that gives objects up does it with `removed { lifecycle { destroy = false } }` in `removed.tf`, so Terraform forgets them without deleting them. The stack that takes them has `import` blocks in `imports.tf`.

R2 stays whole in `prod/cloudflare`. `cloudflare_r2_bucket_cors` and `cloudflare_r2_custom_domain` can't be imported, so moving the `portfolio` and `uploads` buckets would recreate their CORS rules and the `assets` domain.

## 1. Prepare HCP Terraform

1. Create the four new workspaces, `prod-aws-network`, `prod-gcp-network`, `prod-tencent-network` and `prod-apps-renderverse-cloudflare`, with execution mode Local.
2. The moved workspaces keep their names. They run in Local mode, so HCP Terraform doesn't use their working directory, and nothing changes there. If you ever set a working directory or a VCS connection on one, set it to the new path in the table.
3. Each compute stack reads its network stack's outputs with `tfe_outputs`, using the `TF_TOKEN_APP_TERRAFORM_IO` token. Make sure that token can read the network workspaces. Under each network workspace's Settings > General > Remote state sharing, share its state with its compute workspace: `prod-aws-network` with `prod-aws`, `prod-gcp-network` with `prod-gcp`, and `prod-tencent-network` with `prod-tencent`.

## 2. Lock the tfe provider

The compute stacks now need `hashicorp/tfe`. Add it to their lock files for the platforms the other providers list, and commit the result:

```
for stack in prod/aws/ec2 prod/gcp/gce prod/tencent/lighthouse; do
  (cd "terraform/$stack" && terraform providers lock -platform=linux_amd64 -platform=linux_arm64 -platform=darwin_amd64 -platform=darwin_arm64)
done
```

## 3. Save the Pages deploy token

After the move, `prod/cloudflare` no longer outputs `pages_deploy_token`, and the imported token in `prod/apps/renderverse/cloudflare` has no value, because Cloudflare only returns a token's value when it creates it. The token itself keeps working. Before you merge, read it from the old stack on `main` and save it as the `CLOUDFLARE_PAGES_TOKEN` secret, which the Deploy app workflow uses:

```
cd terraform/environments/prod/cloudflare && terraform init && terraform output -raw pages_deploy_token
```

To get a new value later, replace the token with `terraform apply -replace=cloudflare_api_token.pages_deploy` in `terraform/prod/apps/renderverse/cloudflare` and save the new output.

## 4. Find the import ids

Read the ids from the old workspaces, which still hold the objects until the merge. Export the variables from the README's Setup section, run `terraform init` in each directory, and use only `terraform state list` and `terraform state show`, which read state and change nothing. Add the values to the new stacks' `terraform.tfvars` in this pull request.

**`prod/apps/renderverse/cloudflare`.** In `terraform/environments/prod/cloudflare` on `main`:

| Import | Id | How to find it |
| --- | --- | --- |
| `module.pages.cloudflare_pages_project.this` | `<account_id>/renderverse` | Built from `account_id`, nothing to add |
| `module.pages.cloudflare_pages_domain.this["kelvinchong.dev"]`, `["www.kelvinchong.dev"]` | `<account_id>/renderverse/<domain>` | Built from `account_id`, nothing to add |
| `module.pages.cloudflare_dns_record.this["kelvinchong.dev"]`, `["www.kelvinchong.dev"]` | `<zone_id>/<record_id>` | The `id` in `terraform state show 'module.pages.cloudflare_dns_record.this["kelvinchong.dev"]'`, and the same for `www` |
| `cloudflare_api_token.pages_deploy` | `<token_id>` | The `id` in `terraform state show cloudflare_api_token.pages_deploy` |

```
import_dns_record_ids = {
  "kelvinchong.dev"     = "<record id>"
  "www.kelvinchong.dev" = "<record id>"
}
import_pages_deploy_token_id = "<token id>"
```

These two variables have no default, so this stack's plan fails until they are set.

**Network stacks.** In each cloud's compute stack on this branch (`prod/aws/ec2`, `prod/gcp/gce`, `prod/tencent/lighthouse`), run `terraform state list | grep module.network`. A cloud lists its network only if its stack was ever applied. For each cloud that lists one, set the network stack's import variable. Leave it unset for a cloud that lists nothing, so its first apply creates the network as before.

| Stack | Variable in `terraform.tfvars` | Import id |
| --- | --- | --- |
| `prod/aws/network` | `import_security_group_id = "sg-..."` | The `id` in `terraform state show module.network.aws_security_group.this` |
| `prod/gcp/network` | `import_network = true` | `projects/<project_id>/global/networks/blacksite` and `projects/<project_id>/regions/asia-southeast1/subnetworks/blacksite`, built from `TF_VAR_project_id` and `region` |
| `prod/tencent/network` | `import_firewall_template_id = "lhft-..."` | The `id` in `terraform state show module.network.tencentcloud_lighthouse_firewall_template.this` |

## 5. Read the plans

The Plan workflow plans the stacks in parallel. Deploy applies them one at a time in this order, so each stack gives objects up before the next takes them, and each network exists before its compute stack reads it. Check that every plan matches.

| Order | Stack | Expected plan |
| --- | --- | --- |
| 1 | `shared/tailscale` | No changes |
| 2 | `shared/cloudflare` | No changes |
| 3 | `prod/cloudflare` | 0 to add, 0 to change, 0 to destroy. 6 objects no longer managed: the Pages project, its 2 domains and 2 records, and `cloudflare_api_token.pages_deploy`. The `pages_deploy_token` output goes |
| 4 | `prod/apps/renderverse/cloudflare` | 6 to import, 0 to add, 0 to change, 0 to destroy |
| 5 | `prod/<cloud>/network` | 1 to import on AWS and Tencent, 2 on GCP, 0 to add, 0 to change, 0 to destroy. No changes on Contabo, which has no network stack |
| 6 | `prod/<cloud>/<compute>` | 0 to add, 0 to change, 0 to destroy. On AWS and Tencent 1 object, on GCP 2, no longer managed under `module.network`. No changes on Contabo |
| 7 | `prod/apps/renderverse/bytebase` | No changes |

Plan and Deploy only run the active cloud's stacks. On this pull request the active cloud's compute plan is expected to fail: `tfe_outputs` reads the new network workspace, which has no state until Deploy applies the network stack. Deploy applies the network first, so the compute stack plans and applies there. Read its pull request plan again by running the Plan workflow on a later pull request, or check the compute step of the Deploy run.

An import that shows an in-place update means the provider reads the object back differently. Don't merge: match the configuration to the object first.

## 6. Merge, then clean up

Merge the pull request. Deploy applies the stacks in the order above.

Then open a pull request that deletes, for the stacks Deploy applied:

- `imports.tf`, the `import_*` variables and their `terraform.tfvars` lines in `prod/apps/renderverse/cloudflare` and the active cloud's network stack;
- `removed.tf` in `prod/cloudflare` and the active cloud's compute stack.

Keep `imports.tf` and `removed.tf` for a cloud whose old state held a network but isn't active. They run when [move-host](move-host.md) makes that cloud active, and you clean them up after that.

## 7. Create the vault and deploy the apps

Create `ansible/inventories/prod/group_vars/renderverse/vault.yml` and save `ANSIBLE_VAULT_PASSWORD`, `GHCR_TOKEN` and `CLOUDFLARE_PAGES_TOKEN`, as the README's [Deploy an app](../../README.md#deploy-an-app) section describes. Once the vault exists, Deploy and Backup need `ANSIBLE_VAULT_PASSWORD` too, because Ansible decrypts every group's variables.

Run the first deploy with every service, so the root `.env` holds every image. It has no earlier digests to roll back to.
