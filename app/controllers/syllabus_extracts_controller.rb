class SyllabusExtractsController < ApplicationController
  def create
    result = SyllabusTextExtractor.new.extract(params[:file])
    if result.ok?
      render json: {
        text: result.text,
        filename: result.filename,
        pages: result.pages,
        truncated: result.truncated
      }, status: :ok
    else
      render json: { error: result.error }, status: :unprocessable_entity
    end
  end
end
