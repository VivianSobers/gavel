defmodule GavelWeb.RequireHandle do
  @moduledoc false

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [redirect: 2]

  def session(conn), do: %{"return_to" => conn.request_path}

  def on_mount(:default, _params, %{"handle" => handle}, socket) when is_binary(handle) do
    {:cont, assign(socket, :handle, handle)}
  end

  def on_mount(:default, _params, session, socket) do
    query = URI.encode_query(%{"return_to" => session["return_to"]})
    {:halt, redirect(socket, to: "/join?" <> query)}
  end
end
