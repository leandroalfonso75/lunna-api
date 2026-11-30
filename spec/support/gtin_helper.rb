# EAN-13 válido a partir de 12 dígitos (dígito verificador calculado), para os specs.
module GtinHelper
  def ean13(base12)
    digits = base12.to_s.rjust(12, "0").chars.map(&:to_i)
    sum = digits.reverse.each_with_index.sum { |d, i| i.even? ? d * 3 : d }
    "#{base12.to_s.rjust(12, '0')}#{(10 - sum % 10) % 10}"
  end
end

RSpec.configure { |c| c.include GtinHelper }
