defmodule GavelWeb.RequireHandleTest do
  use GavelWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias GavelWeb.RequireHandle

  for {path, destination} <- [
        {"/", "/join?return_to=%2F"},
        {"/auctions/new", "/join?return_to=%2Fauctions%2Fnew"},
        {"/auctions/missing", "/join?return_to=%2Fauctions%2Fmissing"}
      ] do
    test "requires a handle at #{path}", %{conn: conn} do
      assert {:error, {:redirect, %{to: unquote(destination)}}} = live(conn, unquote(path))
    end
  end

  test "treats a nil handle as missing", %{conn: conn} do
    conn = init_test_session(conn, handle: nil)

    assert {:error, {:redirect, %{to: "/join?return_to=%2F"}}} = live(conn, "/")
  end

  test "continues with the session handle assigned" do
    assert {:cont, socket} =
             RequireHandle.on_mount(
               :default,
               %{},
               %{"handle" => "bidder"},
               %Phoenix.LiveView.Socket{}
             )

    assert socket.assigns.handle == "bidder"
  end

  test "allows a bidder to connect to the auction list", %{conn: conn} do
    conn = init_test_session(conn, handle: "bidder")

    assert {:ok, _view, html} = live(conn, "/")
    assert html =~ "Auctions"
  end
end
