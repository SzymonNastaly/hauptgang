module AuthorizationServer
  class AuthorizationsController < Doorkeeper::AuthorizationsController
    layout "authentication"

    # The consent screen must never be framed: one click on Allow grants access.
    content_security_policy { |policy| policy.frame_ancestors :none }
  end
end
