spark_locals_without_parens = [
  agentspaces: 0,
  agentspaces: 1,
  agentspaces: 2,
  sub_attribute: 1,
  email_attribute: 1,
  name_attribute: 1,
  locale_attribute: 1,
  identity: 1,
  link_by_email?: 1,
  register: 1,
  sign_in_action_name: 1,
  register_action_name: 1,
  update_action_name: 1,
  approve_action_name: 1,
  signup_data_attributes: 1
]

[
  import_deps: [:ash, :ash_authentication, :ash_postgres],
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  locals_without_parens: spark_locals_without_parens,
  export: [locals_without_parens: spark_locals_without_parens]
]
