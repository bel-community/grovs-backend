class CreateTrackingSources < ActiveRecord::Migration[8.1]
  def change
    create_table :tracking_sources do |t|
      t.string :name, null: false
      t.string :kind
      t.references :same_as, foreign_key: { to_table: :tracking_sources }
      t.timestamps
    end
    add_index :tracking_sources, :name, unique: true
  end
end
