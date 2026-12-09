# GitLab managed state for prod/azure-dr. Project 4211 = platform/infrastructure.
address        = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/azure-dr-prod"
lock_address   = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/azure-dr-prod/lock"
unlock_address = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/azure-dr-prod/lock"
lock_method    = "POST"
unlock_method  = "DELETE"
retry_wait_min = 5
