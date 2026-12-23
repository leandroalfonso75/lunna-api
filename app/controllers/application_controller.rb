class ApplicationController < ActionController::API
  include ErrorRendering
  include Authentication
  include SubscriptionGate
  include SectionAuthorization
  include Payloads
  include ImageCredits
end
