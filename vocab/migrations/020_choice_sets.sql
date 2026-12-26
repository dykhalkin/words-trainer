-- Hard multiple-choice material, prepared ahead by AI and blind-checked. The key is made from
-- the card's content, so an edited card needs a new set and equal cards share one.
CREATE TABLE choice_sets (
    card_key TEXT PRIMARY KEY,
    gaps JSONB NOT NULL DEFAULT '[]',
    meanings JSONB NOT NULL DEFAULT '[]',
    attempts INTEGER NOT NULL DEFAULT 1,
    prepared_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
