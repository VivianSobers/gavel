defmodule Gavel.ReleaseTest do
  use Gavel.DataCase, async: false

  test "migrate is idempotent against the test database" do
    versions = Ecto.Migrator.migrated_versions(Repo)
    assert versions != []

    assert :ok = Gavel.Release.migrate()
    assert Ecto.Migrator.migrated_versions(Repo) == versions

    assert :ok = Gavel.Release.migrate()
    assert Ecto.Migrator.migrated_versions(Repo) == versions
  end
end
