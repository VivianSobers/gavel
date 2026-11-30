defmodule GavelWeb.HandleHTML do
  use GavelWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>Choose a bidder handle</.header>
      <.form for={@form} action={~p"/join"} id="handle-form">
        <.input field={@form[:handle]} label="Handle" required />
        <.input field={@form[:return_to]} type="hidden" />
        <p :if={@error} role="alert" class="text-error">{@error}</p>
        <.button variant="primary">Join</.button>
      </.form>
    </Layouts.app>
    """
  end
end
