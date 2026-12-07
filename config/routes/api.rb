namespace :api, defaults: { format: :json } do
  namespace :v1 do
    get :state, to: "state#show"
    get "agent/context", to: "agent_contexts#show", format: false
    get "agent/context.md", to: "agent_contexts#markdown", format: false
    post "timer/start", to: "timers#start"
    post "timer/stop", to: "timers#stop"
    get :events, to: "events#show", format: false
    put "context_feeds/:name", to: "context_feeds#update", format: false
    put "day_plans/:study_date", to: "day_plans#update", format: false
    put "check_ins/:study_date", to: "check_ins#update", format: false
    put "commitments/:id/outcome", to: "outcomes#commitment", format: false
    put "items/:id/completion", to: "outcomes#item", format: false
  end
end
