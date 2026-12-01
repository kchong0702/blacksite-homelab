# Add a database to Bytebase

1. In Supabase, open Connect and copy the session pooler details. The host is `aws-0-<region>.pooler.supabase.com`, the port is `5432` and the user is `postgres.<project-ref>`.
2. Add that user and its password to the `APP_TF_VARS` secret, under the stack that registers the database. For ops-api they are `ops_api_db_username` and `ops_api_db_password` under `prod/apps/renderverse/bytebase`, such as `{"prod/apps/renderverse/bytebase": {"ops_api_db_username": "postgres.<project-ref>", "ops_api_db_password": "…"}}`. Plan infra and Deploy infra write each stack's entry to its `secrets.auto.tfvars.json`.
3. Open a pull request with the connection details.
   - For ops-api, create `terraform/prod/apps/renderverse/bytebase/terraform.tfvars` with `ops_api_db = { host = "<pooler host>" }`. The port, database and SSL settings have defaults.
   - For another database, add a `bytebase_instance` to `terraform/prod/apps/renderverse/bytebase/main.tf`, or to `terraform/prod/apps/<app>/bytebase/main.tf` for another app's database, with `use_ssl = true` and a matching connection variable in `variables.tf` and `terraform.tfvars`. Add its username and password as sensitive variables, and add their values to that stack's entry in `APP_TF_VARS`.
   - To back the database up, add it to `pg_backup_databases` in `ansible/inventories/production/group_vars/backup_servers/pg_backup.yml` with a `url_env` name. Save the full connection URL as a secret of that name in the `production` environment and map it in the `configuration` job's "Run the playbook" step of `.github/workflows/deploy-infra.yml`.
4. Check the `databases` plan in the pull request and merge it. Deploy infra registers the instance in Bytebase and installs the new backup settings.
