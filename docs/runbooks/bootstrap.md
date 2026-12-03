# Bootstrap

Run these steps once, in order. First create the `production-plan`, `production` and `renderverse-production` environments, as the README's [Create the environments](../../README.md#create-the-environments) section describes. Save every value as the secret or variable named under [GitHub repository settings](../../README.md#github-repository-settings), in the repository or the environments its table names. Each credential that `production-plan` holds is a read-only one, created next to the write one in the same step. Steps 1 to 5 only create credentials, and Apply infra does every Terraform apply, from a pull request's `/apply` comment. Leave `ACTIVE_CLOUD` unset until step 4, so Deploy infra skips and Plan infra plans no cloud stack until the credentials exist. Save `TF_PLAN_PASSPHRASE`, generated with `openssl rand -base64 32`, in both `production-plan` and `production`.

1. In the Cloudflare dashboard, under R2, create the bucket `blacksite-tfstate` with location Automatic and public access off. It holds every stack's state, and Terraform can't create the bucket it keeps its own state in. Then, under R2 > Manage API tokens, create two tokens scoped to that bucket only, and save each one's access key ID and secret access key as `R2_STATE_ACCESS_KEY_ID` and `R2_STATE_SECRET_ACCESS_KEY`:
   - `production`: Object Read & Write.
   - `production-plan`: Object Read only. It can download state but can't write state or the lock file, so the plans run with `-lock=false`.

   Save `CLOUDFLARE_ACCOUNT_ID` in both environments too, since it names the bucket's endpoint. A compute stack finds its network by name, so apply a network stack before its compute stack.
2. In the Tailscale admin console create a first OAuth client with the `policy_file`, `dns` and `feature_settings` scopes. Save it as `TAILSCALE_OAUTH_CLIENT_ID` and `TAILSCALE_OAUTH_CLIENT_SECRET` in `production`, and the tailnet ID as `TAILSCALE_TAILNET`. This client only lasts until step 7, because an OAuth client can only pick tags that already exist in the policy.

   Create a second, read-only client with `policy_file:read`, `devices:posture_attributes:read`, `devices:core:read`, `dns:read`, `feature_settings:read` and `auth_keys:read`, and save it under the same names in `production-plan`. Read scopes take no tags, so this client lasts.

   If the tailnet already has a policy, import it from `terraform/shared/tailscale` with `terraform import module.tailnet.tailscale_acl.this acl`. Export the variables from the README's Setup section first. Import only records state, so it doesn't break the rule that Apply infra does every apply.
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
4. Pick the cloud. Save its write credentials in `production` and its read-only ones in `production-plan`, from the table in the README, then set `ACTIVE_CLOUD` to `aws`, `gcp`, `contabo` or `tencent`. AWS, GCP and Tencent trust the GitHub OIDC token instead of holding keys. Each write identity trusts only the subject `repo:kchong0702@302712713/blacksite-homelab@1453614810:environment:production`, and each read-only one only `repo:kchong0702@302712713/blacksite-homelab@1453614810:environment:production-plan`. The repository uses GitHub's immutable subjects, which add the account and repository IDs, so a deleted repository recreated under the same name can't take these identities. `gh api repos/kchong0702/blacksite-homelab/actions/oidc/customization/sub` prints the prefix as `sub_claim_prefix`. For GCP, first create a project, enable the Compute Engine, IAM and Security Token Service APIs, which the workload identity pool and its login need, and save the project id as `GCP_PROJECT_ID`. The repo is public, so the id stays out of `terraform.tfvars`. Contabo uses the standard `ubuntu-24.04` image, and Tencent the Ubuntu 24.04 blueprint. Create the logins like this.
   - AWS: in IAM, add the OpenID Connect provider `https://token.actions.githubusercontent.com` with the audience `sts.amazonaws.com`. Create two roles for that web identity, each with conditions that `token.actions.githubusercontent.com:aud` equals `sts.amazonaws.com` and `token.actions.githubusercontent.com:sub` equals its environment's subject: one with `AmazonEC2FullAccess` for `production` and one with only `AmazonEC2ReadOnlyAccess` for `production-plan`. Save each role's ARN as `AWS_ROLE_ARN` in its environment.
   - GCP: create the workload identity pool `github` with an OIDC provider `github`, issuer `https://token.actions.githubusercontent.com`, attribute mapping `google.subject=assertion.sub` and `attribute.repository=assertion.repository`, and the condition `assertion.repository == 'kchong0702/blacksite-homelab'`. Save its resource name as `GCP_WORKLOAD_IDENTITY_PROVIDER` in both environments. On the project, grant `roles/compute.instanceAdmin.v1` and `roles/compute.networkAdmin` to the `production` subject's principal, `principal://iam.googleapis.com/projects/<project number>/locations/global/workloadIdentityPools/github/subject/repo:kchong0702@302712713/blacksite-homelab@1453614810:environment:production`, and only `roles/compute.viewer` to the `production-plan` subject's principal. Create no service accounts or keys.
   - Contabo: the API has no read-only key, so the client ID and secret stay the same. Under Users and roles, create a role of type `apiPermission` that grants only `READ` on `/v1/compute/instances` and `/v1/firewalls`, and a user with only that role. Save its email as `CNTB_OAUTH2_USER` and its API password as `CNTB_OAUTH2_PASS`.
   - Tencent: in CAM, under Identity Providers > Role SSO, create an OIDC identity provider, such as `github`, with the URL `https://token.actions.githubusercontent.com`, the client ID `sts.tencentcloudapi.com`, the base64 of the JSON that `https://token.actions.githubusercontent.com/.well-known/jwks` serves as its signing public key, and public key auto-rotation on, so it follows GitHub's key changes. Save its name as the repository variable `TENCENTCLOUD_OIDC_PROVIDER_ID`. Create two roles for that identity provider, each with conditions that `oidc:aud` equals `sts.tencentcloudapi.com` and `oidc:sub` equals its environment's subject: one that can manage Lighthouse and TAT for `production`, and one whose only policy is `{"version":"2.0","statement":[{"effect":"allow","action":["lighthouse:Describe*","tat:Describe*"],"resource":["*"]}]}` for `production-plan`. Save each role's ARN as `TENCENTCLOUD_ROLE_ARN` in its environment.
5. Save `BYTEBASE_POSTGRES_PASSWORD`, generated with `openssl rand -base64 32`, and `OPS_DATABASE_URL`, the Supabase session pooler URL of the ops database, in `production`.
6. Protect `main` in the repository settings. Under Settings > Rules > Rulesets, give the default branch a ruleset that requires a pull request with Required approvals set to 0, requires the `pre-commit`, `commits` and `terraform/apply` checks to pass, with `terraform/apply` from the source GitHub Actions, and requires the branch to be up to date before merging. Apply infra merges with the workflow's token, which can't approve a pull request, so a required approval makes every merge it tries fail. Plan infra runs on every pull request and sets `terraform/apply`, as the README's [The required check](../../README.md#the-required-check) section describes.

   Then create the `plan-all` label with `gh label create plan-all --description "Plan every Terraform stack on this pull request"`, open a pull request with any change, such as a line in this runbook, and add the label. Plan infra plans every stack. Read the plans and comment `/apply`. Apply infra applies the tailnet policy, device approval, the Cloudflare zone settings, R2, the tunnel, Pages and the Caddy, backup and Pages deploy tokens, and the active cloud's network, then merges the pull request. There is no host yet, so Deploy infra's `configuration` skips, and `plan-all` leaves out the `bytebase` stacks.

   Device approval is now on. A device you log in to the tailnet yourself waits until an admin approves it under Machines. Hosts and CI join with pre-approved keys and skip this.
7. Step 6 created `tag:server`, `tag:infra-ci` and `tag:deploy`, so create the long-lived Tailscale OAuth clients.
   1. The Terraform client, with the scopes `policy_file`, `dns`, `feature_settings`, `devices:core:read` and `auth_keys` with `tag:server`. Save it over `TAILSCALE_OAUTH_CLIENT_ID` and `TAILSCALE_OAUTH_CLIENT_SECRET` in `production`, then delete the first client from step 2. Keep the read-only one.
   2. The CI client, with the `auth_keys` scope and `tag:infra-ci`. Save it as `TS_OAUTH_CLIENT_ID` and `TS_OAUTH_SECRET`. CI joined as `tag:infra-ci` can SSH in as `root`, which Ansible uses, and as `deploy`, which Kamal uses.
   3. For each app repo that deploys to the VM, such as renderverse, a client with the `auth_keys` scope and `tag:deploy`, saved in that repo's GitHub secrets. CI joined as `tag:deploy` can SSH in only as `deploy`.

   The app deploy workflows deploy every app's Pages sites with the `pages_deploy_token` output of `prod/cloudflare`, a token that can only edit Pages. Read it with `terraform output -raw pages_deploy_token` in `terraform/prod/cloudflare`, after the init from the README's Setup section, and save it as `CLOUDFLARE_PAGES_TOKEN` in the `renderverse-production` environment, with `CLOUDFLARE_ACCOUNT_ID`.
8. Open a pull request that sets `hosts = { blacksite = { machine_type = "e2-standard-2", subdomains = ["ops", "bytebase"] } }` in the active cloud's compute stack's `terraform.tfvars`, such as `terraform/prod/gcp/gce/terraform.tfvars`, check the plan and comment `/apply`. Apply infra creates the VM, which joins the tailnet as `blacksite` with `tag:server` through cloud-init, or a TencentCloud Automation Tools command on Lighthouse, and points the `ops` and `bytebase` records at the VM's tailnet IP. It then merges the pull request and starts Deploy infra, which runs `site.yml` and installs Bytebase. The host needs 8 GB of memory. On the other clouds, set `instance_type = "t3.large"` on AWS, `product_id = "V153"` (Cloud VPS 4) on Contabo, or on Tencent the `bundle_id` of an 8 GB bundle from `tccli lighthouse DescribeBundles --region ap-singapore`.
9. Open `https://bytebase.kelvinchong.dev` over the tailnet and sign up. The first account becomes the workspace admin. Create a service account with the Workspace Admin role and save it as `BYTEBASE_SERVICE_ACCOUNT` and `BYTEBASE_SERVICE_KEY` in `production`, and set the `BYTEBASE_URL` variable.

   Bytebase has no read-only workspace role, and Workspace Member can't view instances. Under IAM & Admin > Custom Roles, create a role with only the permissions that get and list instances, then a second service account with only that role, and save it under the same names in `production-plan`. If your Bytebase plan has no custom roles, Plan infra can't plan the database stacks without a service account in `production-plan`, and Apply infra only applies planned stacks. Either save the Workspace Admin one there too, which lets any pull request change Bytebase, or leave them out, and a pull request that changes a database stack fails `terraform/apply`.
10. Register the ops database with [add-database](add-database.md). The pull request it opens is the first one where Plan infra plans a `bytebase` stack, now that Bytebase runs and the service account exists.
11. Optionally, connect the OpenTelemetry collector to Grafana Cloud, as the README's [Grafana Cloud](../../README.md#grafana-cloud) section describes. Without it the collector only prints to its logs.
12. Save renderverse's secrets in the `renderverse-production` environment and deploy the app, as the README's [Deploy an app](../../README.md#deploy-an-app) section describes.

To SSH in yourself, run `ssh root@blacksite` from a tailnet device. Admins use Tailscale SSH in check mode, so Tailscale asks you to approve the login in the browser.
