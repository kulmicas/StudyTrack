Rails.application.routes.draw do
  draw :api

  resource :setup, only: %i[ show create ]
  resource :onboarding, only: :show
  resource :settings, only: %i[show update] do
    patch :study_day
    patch :tour
    get :export
    post :restore
    post :reset
    post :integration_tokens, action: :create_integration_token
    delete "integration_tokens/:id", action: :revoke_integration_token, as: :integration_token
  end
  resources :study_preferences, only: %i[create destroy]
  resource :syllabus_extract, only: :create
  resources :ai_models, only: :create
  resource :agent_chat, only: %i[show create] do
    post "changes/:id/undo", action: :undo, as: :undo
    post "replies/:id/undo", action: :undo_turn, as: :undo_turn
    post "confirmations/:id", action: :confirmation, as: :confirmation
    post "check_in", action: :check_in, as: :check_in
    post "replan", action: :replan, as: :replan
    post "onboarding", action: :onboarding, as: :onboarding
  end
  resource :what_now, only: :create
  resource :check_in, only: :show

  root "today#show"
  resources :timers, only: %i[ create destroy ]
  resources :day_plans, param: :study_date, only: %i[ edit update ]
  resources :study_sessions, only: %i[ new create edit update destroy ]
  resources :courses, only: %i[ index show new create edit update ] do
    resources :lists, only: %i[ new create ]
    member do
      patch :archive
      get :intake, to: "course_intakes#show"
      post :intake, to: "course_intakes#create"
    end
  end
  resources :commitments, only: %i[ new create edit update destroy ]
  resources :lists, only: %i[ edit update destroy ]
  resources :items, only: :destroy
  resource :progress, only: :show, controller: :progress
  resource :backup, only: :show
  resources :automatic_backups, only: :show
  patch "items/:item_id/completion", to: "item_completions#update", as: :item_completion
  patch "commitments/:commitment_id/outcome", to: "commitment_outcomes#update", as: :commitment_outcome
  get "up" => "rails/health#show", as: :rails_health_check
end
