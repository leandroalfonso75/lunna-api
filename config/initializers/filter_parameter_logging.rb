# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :token, :password, :secret, :code, :access_token, :refresh_token, :authorization, :openrouter_api_key,
  # cartão de crédito (Configurações › Assinatura): nunca em log
  :number, :ccv, :cvv, :holder_document, :expiry_month, :expiry_year, :credit_card, :creditCard
]
