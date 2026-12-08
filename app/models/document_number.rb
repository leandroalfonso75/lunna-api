# CPF (11 dígitos) e CNPJ (14 dígitos) com dígitos verificadores. Guardamos só os dígitos.
module DocumentNumber
  module_function

  def digits(value) = value.to_s.gsub(/\D/, "")

  def valid?(value)
    number = digits(value)
    return false if number.chars.uniq.size == 1

    case number.size
    when 11 then cpf?(number)
    when 14 then cnpj?(number)
    else false
    end
  end

  def kind(value) = digits(value).size == 14 ? "cnpj" : "cpf"

  def cpf?(number)
    nums = number.chars.map(&:to_i)
    check = ->(size) { (nums.first(size).each_with_index.sum { |n, i| n * (size + 1 - i) } * 10 % 11) % 10 }
    check.call(9) == nums[9] && check.call(10) == nums[10]
  end

  def cnpj?(number)
    nums = number.chars.map(&:to_i)
    weights1 = [ 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2 ]
    weights2 = [ 6 ] + weights1
    digit = lambda do |weights|
      rest = nums.first(weights.size).zip(weights).sum { |n, w| n * w } % 11
      rest < 2 ? 0 : 11 - rest
    end
    digit.call(weights1) == nums[12] && digit.call(weights2) == nums[13]
  end
end
