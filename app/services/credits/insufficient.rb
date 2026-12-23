# Sem crédito para gerar mais uma imagem com IA (Credits::Ledger.hold!).
module Credits
  class Insufficient < StandardError
    def initialize(msg = "Os créditos para imagens com IA acabaram. Compre mais créditos para continuar.") = super
  end
end
