# Only the rules built into tflint, so nothing extra is downloaded.
plugin "terraform" {
  enabled = true
  preset  = "all"
}

# Each module is small and its files are named by topic.
rule "terraform_standard_module_structure" {
  enabled = false
}
