# Bootstrap

Run these steps once, in order. First create the `production-plan`, `production` and `renderverse-production` environments, as the README's [Create the environments](../../README.md#create-the-environments) section describes. Save every value as the secret or variable named under [GitHub repository settings](../../README.md#github-repository-settings), in the repository or the environments its table names. Each credential that `production-plan` holds is a read-only one, created next to the write one in the same step. Steps 1 to 5 only create credentials, and the Deploy infra workflow does every apply. Leave `ACTIVE_CLOUD` unset until step 4, so Deploy infra skips until the credentials exist.

1. Create the HCP Terraform organization and eleven workspaces, each named after its stack's path: `shared-tailscale`, `shared-cloudflare`, `prod-cloudflare`, `prod-aws-network`, `prod-aws-ec2`, `prod-gcp-network`, `prod-gcp-gce`, `prod-tencent-lighthouse`, `prod-contabo-vps`, `prod-apps-renderverse-cloudflare`, `prod-apps-renderverse-bytebase`. Each stack names its workspace in `backend.tf`. Set each workspace's execution mode to Local. A compute stack finds its network by name, so apply a network stack before its compute stack. Save the organization name as `TF_CLOUD_ORGANIZATION`. Then create the three `TF_TOKEN_APP_TERRAFORM_IO` tokens, under Settings > Teams and each team's Team API Token:
   - `production`: a team with the Write permission set on every workspace, or your user token.
   - `production-plan`: a team, such as `infra-plan`, with the Read permission set on every workspace. Read can download state but can't write state or lock a workspace, so the plans run with `-lock=false`.
   - `renderverse-production`: a team, such as `renderverse-deploy`, with custom permissions on `prod-apps-renderverse-cloudflare` that only read state outputs, which `terraform output` needs. It's unverified whether an outputs-only token can run `terraform init` against the cloud backend. If the deploy's `terraform init` fails with it, give the team Read on that workspace instead.

   Teams need HCP Terraform Essentials or above. On an edition without them, save the same token in all three environments, and know that a pull request can then write state.
2. In the Tailscale admin console create a first OAuth client with the `policy_file`, `dns` and `feature_settings` scopes. Save it as `TAILSCALE_OAUTH_CLIENT_ID` and `TAILSCALE_OAUTH_CLIENT_SECRET` in `production`, and the tailnet name as `TAILSCALE_TAILNET`. This client only lasts until step 7, because an OAuth client can only pick tags that already exist in the policy.

   Create a second, read-only client with `policy_file:read`, `devices:posture_attributes:read`, `devices:core:read`, `dns:read`, `feature_settings:read` and `auth_keys:read`, and save it under the same names in `production-plan`. Read scopes take no tags, so this client lasts.

   If the tailnet already has a policy, import it from `terraform/shared/tailscale` with `terraform import module.tailnet.tailscale_acl.this acl`. Export the variables from the README's Setup section first. Import only records state, so it doesn't break the rule that Deploy infra does every apply.
3. Create the Cloudflare API token from the Create Additional Tokens template, because only that template carries User > API Tokens > Edit, which `cloudflare_api_token` needs. Add these permissions.
   - Account > Cloudflare Pages > Edit
   - Account > Workers R2 Storage > Edit
   - Account > Cloudflare Tunnel > Edit
   - Zone > Zone Settings > Edit
   - Zone > DNS > Edit
   - Zone > Zone > Read

   Scope the token to the account and to the `kelvinchong.dev` zone. The provider docs call the Edit level Write. Save it as `CLOUDFLARE_API_TOKEN` in `production`, and `CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_ZONE_ID` in both `production` and `production-plan`.

   Then create the read-only token for `production-plan` with Create Custom Token, scoped the same way, with these permissions.
   - User > API Tokens > Read
   - Account > Cloudflare Pages > Read
   - Account > Workers R2 Storage > Read
   - Account > Cloudflare Tunnel > Read
   - Zone > Zone Settings > Read
   - Zone > DNS > Read
   - Zone > Zone > Read

   If the custom token form doesn't offer User > API Tokens > Read, create the token with `POST /user/tokens` and the token above instead, as Cloudflare's [Create tokens via API](https://developers.cloudflare.com/fundamentals/api/how-to/create-via-api/) describes. Save it as `CLOUDFLARE_API_TOKEN` in `production-plan`.

   If a `renderverse` Pages project, its custom domains or DNS records for the apex, `www` or `ezbot` already exist, import them with the commands below: the Pages ones from `terraform/prod/apps/renderverse/cloudflare` and the `ezbot` record from `terraform/prod/cloudflare`. Otherwise delete the old records in the dashboard. R2 creates the `assets` record itself, so delete an existing `assets` record rather than importing it.

   ```
   terraform import 'module.pages.cloudflare_pages_project.this' '<account_id>/renderverse'
   terraform import 'module.pages.cloudflare_pages_domain.this["kelvinchong.dev"]' '<account_id>/renderverse/kelvinchong.dev'
   terraform import 'module.pages.cloudflare_pages_domain.this["www.kelvinchong.dev"]' '<account_id>/renderverse/www.kelvinchong.dev'
   terraform import 'module.pages.cloudflare_dns_record.this["kelvinchong.dev"]' '<zone_id>/<record_id>'
   terraform import 'module.pages.cloudflare_dns_record.this["www.kelvinchong.dev"]' '<zone_id>/<record_id>'
   terraform import 'module.tunnel.cloudflare_dns_record.this["ezbot.kelvinchong.dev"]' '<zone_id>/<record_id>'
   ```

   Find each record id with `GET /zones/<zone_id>/dns_records?name=<hostname>` or in the dashboard URL of the record.
4. Pick the cloud. Save its write credentials in `production` and its read-only ones in `production-plan`, from the table in the README, then set `ACTIVE_CLOUD` to `aws`, `gcp`, `contabo` or `tencent`. For GCP, first create a project, enable the Compute Engine API and save the project id as `GCP_PROJECT_ID`. The repo is public, so the id stays out of `terraform.tfvars`. Contabo and Tencent need no lookups. Contabo uses Cloud VPS 4 (`V153`) and the standard `ubuntu-24.04` image. Tencent uses the Ubuntu 24.04 blueprint and picks the 2 vCPU, 4 GB Starter bundle by its specs. Create the read-only credentials like this.
   - AWS: an IAM user with only the `AmazonEC2ReadOnlyAccess` managed policy, and an access key for it.
   - GCP: a service account with only `roles/compute.viewer` on the project, and a JSON key for it.
   - Contabo: the API has no read-only key, so the client ID and secret stay the same. Under Users and roles, create a role of type `apiPermission` that grants only `READ` on `/v1/compute/instances` and `/v1/firewalls`, and a user with only that role. Save its email as `CNTB_OAUTH2_USER` and its API password as `CNTB_OAUTH2_PASS`.
   - Tencent: a CAM sub-user with programmatic access and one custom policy, `{"version":"2.0","statement":[{"effect":"allow","action":["lighthouse:Describe*","tat:Describe*"],"resource":["*"]}]}`, and an API key for it.
5. Save `BYTEBASE_POSTGRES_PASSWORD`, generated with `openssl rand -base64 32`, and `OPS_DATABASE_URL`, the Supabase session pooler URL of the ops database, in `production`.
6. Protect `main` in the repository settings. Under Branches, add a rule for `main` that requires a pull request, requires the `pre-commit` and `commits` checks to pass, and requires the branch to be up to date before merging. Plan infra only runs when `terraform/` changes, so it can't be a required check, but the up-to-date rule makes it plan again against the latest `main`. Read that plan before merging, and Deploy infra applies the same change.

   Then run the Deploy infra workflow from the Actions tab. It applies the tailnet policy, device approval, the Cloudflare zone settings, R2, the tunnel, Pages and the Caddy, backup and Pages deploy tokens. There is no host yet, so `configuration` and `databases` skip.

   Device approval is now on. A device you log in to the tailnet yourself waits until an admin approves it under Machines. Hosts and CI join with pre-approved keys and skip this.
7. Step 6 created `tag:server`, `tag:infra-ci` and `tag:deploy`, so create the long-lived Tailscale OAuth clients.
   1. The Terraform client, with the scopes `policy_file`, `dns`, `feature_settings`, `devices:core:read` and `auth_keys` with `tag:server`. Save it over `TAILSCALE_OAUTH_CLIENT_ID` and `TAILSCALE_OAUTH_CLIENT_SECRET` in `production`, then delete the first client from step 2. Keep the read-only one.
   2. The CI client, with the `auth_keys` scope and `tag:infra-ci`. Save it as `TS_OAUTH_CLIENT_ID` and `TS_OAUTH_SECRET`. CI joined as `tag:infra-ci` can SSH in as `root`, which Ansible uses, and as `deploy`, which Kamal uses.
   3. For each app repo that deploys to the VM, such as renderverse, a client with the `auth_keys` scope and `tag:deploy`, saved in that repo's GitHub secrets. CI joined as `tag:deploy` can SSH in only as `deploy`.

   The app deploy workflows deploy every app's Pages sites with the `pages_deploy_token` output of `prod/cloudflare`, a token that can only edit Pages. Read it with `terraform output -raw pages_deploy_token` in `terraform/prod/cloudflare`, after the init from the README's Setup section, and save it as `CLOUDFLARE_PAGES_TOKEN` in the `renderverse-production` environment, with `CLOUDFLARE_ACCOUNT_ID` and the `renderverse-production` token from step 1 as `TF_TOKEN_APP_TERRAFORM_IO`.
8. Open a pull request that sets `hosts = { blacksite = { size = "medium", subdomains = ["ops", "bytebase"] } }` in the active cloud's compute stack's `terraform.tfvars`, such as `terraform/prod/aws/ec2/terraform.tfvars`, check the plan and merge it. Deploy infra creates the VM, which joins the tailnet as `blacksite` with `tag:server` through cloud-init, or a TencentCloud Automation Tools command on Lighthouse. It then points the `ops` and `bytebase` records at the VM's tailnet IP and runs `site.yml`.
9. Open `https://bytebase.kelvinchong.dev` over the tailnet and sign up. The first account becomes the workspace admin. Create a service account with the Workspace Admin role and save it as `BYTEBASE_SERVICE_ACCOUNT` and `BYTEBASE_SERVICE_KEY` in `production`, and set the `BYTEBASE_URL` variable.

   Bytebase has no read-only workspace role, and Workspace Member can't view instances. Under IAM & Admin > Custom Roles, create a role with only the permissions that get and list instances, then a second service account with only that role, and save it under the same names in `production-plan`. If your Bytebase plan has no custom roles, leave them out of `production-plan`, and Plan infra skips the database plans.
10. Register the ops database with [add-database](add-database.md). The pull request it opens is the first one where `databases` runs.
11. Optionally, connect the OpenTelemetry collector to Grafana Cloud, as the README's [Grafana Cloud](../../README.md#grafana-cloud) section describes. Without it the collector only prints to its logs.
12. Save renderverse's secrets in the `renderverse-production` environment and deploy the app, as the README's [Deploy an app](../../README.md#deploy-an-app) section describes.

To SSH in yourself, run `ssh root@blacksite` from a tailnet device. Admins use Tailscale SSH in check mode, so Tailscale asks you to approve the login in the browser.
