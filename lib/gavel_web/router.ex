defmodule GavelWeb.Router do
  use GavelWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {GavelWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", GavelWeb do
    get "/healthz", HealthController, :index
  end

  scope "/", GavelWeb do
    pipe_through :browser

    get "/join", HandleController, :new
    post "/join", HandleController, :create

    live_session :bidders,
      on_mount: GavelWeb.RequireHandle,
      session: {GavelWeb.RequireHandle, :session, []} do
      live "/", AuctionLive.Index
      live "/auctions/new", AuctionLive.New
      live "/auctions/:id", AuctionLive.Show
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", GavelWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard in development
  if Application.compile_env(:gavel, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: GavelWeb.Telemetry
    end
  end
end
