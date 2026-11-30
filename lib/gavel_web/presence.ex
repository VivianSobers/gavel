defmodule GavelWeb.Presence do
  @moduledoc false

  use Phoenix.Presence, otp_app: :gavel, pubsub_server: Gavel.PubSub
end
