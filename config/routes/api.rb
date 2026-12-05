namespace :api, defaults: { format: :json } do
  namespace :v1 do
    get :state, to: "state#show"
    post "timer/start", to: "timers#start"
    post "timer/stop", to: "timers#stop"
    get :events, to: "events#show", format: false
    put "context_feeds/:name", to: "context_feeds#update", format: false
  end
end
