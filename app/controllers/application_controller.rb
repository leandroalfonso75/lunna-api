class ApplicationController < ActionController::API
  include ErrorRendering
  include Authentication
  include SectionAuthorization
  include Payloads
end
