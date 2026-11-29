module McpServer
  # Who is calling, and everything a tool may reach. Built once per tool call
  # from the verified token.
  class Caller
    attr_reader :user

    def self.from(auth_info)
      new(User.find(auth_info.subject))
    end

    def initialize(user)
      @user = user
    end
  end
end
