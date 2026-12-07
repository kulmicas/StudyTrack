namespace :api, defaults: { format: :json } do
  namespace :v1 do
    get :state, to: "state#show"
    get "agent/context", to: "agent_contexts#show", format: false
    get "agent/context.md", to: "agent_contexts#markdown", format: false
    get "agent/guide.md", to: "guides#agent", format: false
    get "openapi.yaml", to: "guides#openapi", format: false
    post "timer/start", to: "timers#start"
    post "timer/stop", to: "timers#stop"
    get :events, to: "events#show", format: false
    put "context_feeds/:name", to: "context_feeds#update", format: false
    put "day_plans/:study_date", to: "day_plans#update", format: false
    put "check_ins/:study_date", to: "check_ins#update", format: false
    put "commitments/:id/outcome", to: "outcomes#commitment", format: false
    put "items/:id/completion", to: "outcomes#item", format: false
    put "lists/:id/completion", to: "outcomes#list", format: false
    post "courses", to: "courses#create", format: false
    patch "courses/:id", to: "courses#update", format: false
    post "commitments", to: "commitments#create", format: false
    patch "commitments/:id", to: "commitments#update", format: false
    delete "commitments/:id", to: "commitments#destroy", format: false
    get "lists/:id", to: "lists#show", format: false
    post "lists", to: "lists#create", format: false
    patch "lists/:id", to: "lists#update", format: false
    delete "lists/:id", to: "lists#destroy", format: false
    delete "items/:id", to: "items#destroy", format: false
    post "preferences", to: "preferences#create", format: false
    patch "preferences/:id", to: "preferences#update", format: false
    delete "preferences/:id", to: "preferences#destroy", format: false
  end
end
