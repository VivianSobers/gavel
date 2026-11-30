defmodule GavelWeb.HandleController do
  use GavelWeb, :controller

  def new(conn, params), do: render_form(conn, params, nil)

  def create(conn, params) do
    with handle when is_binary(handle) <- params["handle"],
         true <- Regex.match?(~r/\A[a-z0-9_]{3,24}\z/, handle) do
      conn
      |> put_session(:handle, handle)
      |> redirect(to: return_path(params["return_to"]))
    else
      _ -> render_form(conn, params, "Use 3-24 lowercase letters, numbers, or underscores.")
    end
  end

  defp render_form(conn, params, error) do
    render(conn, :new,
      form: Phoenix.Component.to_form(Map.take(params, ["handle", "return_to"])),
      error: error
    )
  end

  defp return_path(path) do
    if Phoenix.URL.classify_local_path(path) == :ok, do: path, else: "/"
  end
end
