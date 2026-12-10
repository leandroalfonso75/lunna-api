# O Lunna local roda com LUNNA_ML_PROMO_WRITES=off (só simula promoções); os testes partem sempre da escrita ligada.
ENV.delete("LUNNA_ML_PROMO_WRITES")
