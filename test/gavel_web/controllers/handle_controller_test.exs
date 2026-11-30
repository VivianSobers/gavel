defmodule GavelWeb.HandleControllerTest do
  use GavelWeb.ConnCase, async: true

  test "join form preserves the return path", %{conn: conn} do
    html = conn |> get("/join", return_to: "/auctions/new") |> html_response(200)
    document = LazyHTML.from_document(html)

    assert document |> LazyHTML.query("form") |> LazyHTML.attribute("action") == ["/join"]
    assert document |> LazyHTML.query("form") |> LazyHTML.attribute("method") == ["post"]
    assert document |> LazyHTML.query("input[name=handle]") |> Enum.count() == 1

    assert document |> LazyHTML.query("input[name=return_to]") |> LazyHTML.attribute("value") == [
             "/auctions/new"
           ]

    assert document |> LazyHTML.query("input[name=_csrf_token]") |> Enum.count() == 1
  end

  for handle <- ["a_1", String.duplicate("a", 24)] do
    test "stores valid handle #{handle} and redirects locally", %{conn: conn} do
      conn = post(conn, "/join", handle: unquote(handle), return_to: "/auctions/new?from=join")

      assert redirected_to(conn) == "/auctions/new?from=join"
      assert get_session(conn, :handle) == unquote(handle)
    end
  end

  for handle <- ["ab", "Bidder", "<b>", String.duplicate("a", 25), "bidder\n", ""] do
    test "rejects invalid handle #{inspect(handle)}", %{conn: conn} do
      conn = post(conn, "/join", handle: unquote(handle), return_to: "/auctions/new")
      html = html_response(conn, 200)
      document = LazyHTML.from_document(html)

      assert get_session(conn, :handle) == nil
      assert html =~ "Use 3-24 lowercase letters, numbers, or underscores."
      assert document |> LazyHTML.query("form") |> Enum.count() == 1

      assert document |> LazyHTML.query("input[name=handle]") |> LazyHTML.attribute("value") == [
               unquote(handle)
             ]

      assert document |> LazyHTML.query("input[name=return_to]") |> LazyHTML.attribute("value") ==
               [
                 "/auctions/new"
               ]

      refute html =~ "<b>"
    end
  end

  for return_to <- [
        nil,
        "//evil.com",
        "https://evil.com",
        "auctions/new",
        "/\\evil.com",
        "/%09/evil.com"
      ] do
    test "falls back to root for return path #{inspect(return_to)}", %{conn: conn} do
      params = %{"handle" => "bidder"}

      params =
        if unquote(return_to), do: Map.put(params, "return_to", unquote(return_to)), else: params

      conn = post(conn, "/join", params)

      assert redirected_to(conn) == "/"
      assert get_session(conn, :handle) == "bidder"
    end
  end
end
