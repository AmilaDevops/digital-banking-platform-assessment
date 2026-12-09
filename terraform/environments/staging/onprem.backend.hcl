# GitLab managed state for staging/onprem. Project 4211 = platform/infrastructure.
address        = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/onprem-staging"
lock_address   = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/onprem-staging/lock"
unlock_address = "https://gitlab.bank.local/api/v4/projects/4211/terraform/state/onprem-staging/lock"
lock_method    = "POST"
unlock_method  = "DELETE"
retry_wait_min = 5
