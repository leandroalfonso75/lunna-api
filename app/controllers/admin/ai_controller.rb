# Painel do Lunna › Inteligência artificial (10/12/2026): a IA única do Lunna.
# GET   /api/admin/ai → chave (só os 4 últimos caracteres), modelos, alerta e o consumo por empresa (mês atual e anterior)
# PATCH /api/admin/ai {openrouter_api_key?, remove_openrouter_api_key?, ai_text_model, ai_vision_model, ai_image_model}
#   confere cada modelo na OpenRouter (GET /models, sem custo) antes de salvar; salvar limpa o alerta.
module Admin
  class AiController < BaseController
    def show
      render json: payload
    end

    def update
      s = PlatformSetting.current
      attrs = params.permit(:ai_text_model, :ai_vision_model, :ai_image_model).to_h
      text = attrs.fetch("ai_text_model", s.ai_text_model).to_s.strip
      vision = attrs.key?("ai_vision_model") ? attrs["ai_vision_model"].to_s.strip.presence : s.ai_vision_model
      image = attrs.fetch("ai_image_model", s.ai_image_model).to_s.strip
      errors = [
        attrs.key?("ai_text_model") && text.present? && Ai::Platform.check_model(text, http: http),
        vision && attrs.key?("ai_vision_model") && Ai::Platform.check_model(vision, needs_image_input: true, http: http),
        !vision && attrs.key?("ai_text_model") && text.present? && Ai::Platform.check_model(text, needs_image_input: true, http: http)&.then { |e| "#{e} Informe um modelo para ler fotos." },
        attrs.key?("ai_image_model") && image.present? && Ai::Platform.check_model(image, needs_image_output: true, http: http)
      ].select { |e| e.is_a?(String) }
      return render_errors(errors, status: :unprocessable_content) if errors.any?

      s.assign_attributes(ai_text_model: text, ai_vision_model: vision, ai_image_model: image, updated_by_email: Current.user.email)
      if ActiveModel::Type::Boolean.new.cast(params[:remove_openrouter_api_key])
        s.openrouter_api_key = nil
      elsif params[:openrouter_api_key].present?
        s.openrouter_api_key = params[:openrouter_api_key].to_s.strip
      end
      s.save!
      Ai::Platform.clear_alert!
      render json: payload
    rescue ActiveRecord::RecordInvalid => e
      render_errors(e.record.errors.full_messages, status: :unprocessable_content)
    end

    private

    def http = nil # Ai::Platform.check_model usa o Faraday padrão (testes trocam por stub)

    def payload
      s = PlatformSetting.current
      {
        ai: {
          configured: s.openrouter_api_key.present?, key_hint: s.key_hint,
          text_model: s.ai_text_model, vision_model: s.ai_vision_model, image_model: s.ai_image_model,
          updated_by: s.updated_by_email, updated_at: s.updated_at,
          alert: s.ai_alert_at && { model: s.ai_alert_model, message: s.ai_alert_message, at: s.ai_alert_at }
        },
        usage: usage
      }
    end

    # Consumo de IA por empresa no mês atual e no anterior (horário de Brasília): chamadas de texto/visão (AiUsage) e
    # fotos geradas (Criar Produto com IA e Curva ABC), com o custo real em dólar informado pela OpenRouter.
    def usage
      now = Time.current.in_time_zone("America/Sao_Paulo")
      months = { "atual" => now.beginning_of_month..now, "anterior" => (now - 1.month).beginning_of_month..now.beginning_of_month }
      names = Company.pluck(:id, :name).to_h
      months.transform_values do |range|
        rows = Hash.new { |h, k| h[k] = { calls: 0, cost_usd: 0.0 } }
        AiUsage.where(created_at: range).group(:company_id).pluck(:company_id, Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(cost_usd), 0)"))
               .each { |id, n, c| rows[id][:calls] += n; rows[id][:cost_usd] += c.to_f }
        CatalogImageGeneration.where(created_at: range).group(:company_id).pluck(:company_id, Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(cost_usd), 0)"))
                              .each { |id, n, c| rows[id][:calls] += n; rows[id][:cost_usd] += c.to_f }
        generated_photos.where(ml_generated_photos: { created_at: range }).group("ml_accounts.company_id")
                        .pluck(Arel.sql("ml_accounts.company_id"), Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(ml_generated_photos.cost_usd), 0)"))
                        .each { |id, n, c| rows[id][:calls] += n; rows[id][:cost_usd] += c.to_f }
        list = rows.map { |id, v| { company_id: id, company: names[id] || "—", calls: v[:calls], cost_usd: v[:cost_usd].round(4) } }
                   .sort_by { |r| -r[:cost_usd] }
        { companies: list, total_cost_usd: list.sum { |r| r[:cost_usd] }.round(4), calls: list.sum { |r| r[:calls] } }
      end
    end

    def generated_photos
      MlGeneratedPhoto.joins(ml_photo_job: :ml_account)
    end
  end
end
