defmodule Gavel.Repo.Migrations.CreateAuctionLeases do
  use Ecto.Migration

  def change do
    create table(:auction_leases, primary_key: false) do
      add :auction_id, references(:auctions, type: :binary_id), primary_key: true, null: false
      add :owner, :text, null: false
      add :epoch, :bigint, null: false
      add :updated_at, :timestamptz, null: false
    end
  end
end
