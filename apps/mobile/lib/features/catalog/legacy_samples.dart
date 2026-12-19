// Version 1 shipped these groceries in both catalogs. The inventory used
// fixed IDs. The lab copied photos to <id>-<first 12 SHA-256 digits>.jpg,
// and could assign different IDs when the examples were reloaded.
const legacyGroceryPhotos = {
  ('Bravo juice', 'Apple'): (id: 7, hash: 'ecceaf781df5'),
  ('Bravo juice', 'Orange'): (id: 8, hash: '5b121d2078cf'),
  ('Tropicana juice', 'Apple'): (id: 9, hash: '389cb7ce8217'),
  ('Tropicana juice', 'Mandarin Morning'): (id: 10, hash: '432ff68b2c71'),
  ('Arla milk', 'Standard 3%'): (id: 11, hash: 'e4d0b2361331'),
  ('Arla milk', 'Medium fat 1.5%'): (id: 12, hash: '84bec4a328ee'),
  ('Oatly oat drink', 'Original'): (id: 13, hash: 'd44705462a68'),
  ('Oatly oatgurt', 'Natural'): (id: 14, hash: '15dc4d76e710'),
  ('Alpro soy drink', 'Fresh'): (id: 15, hash: '39fd57c42c20'),
  ('Alpro soygurt', 'Blueberry'): (id: 16, hash: '828ee4592098'),
  ('Yoggi yoghurt', 'Strawberry'): (id: 17, hash: 'cc0f56ccf957'),
  ('Yoggi yoghurt', 'Vanilla'): (id: 18, hash: '295e7700d522'),
};
