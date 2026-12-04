import { initializeApp, applicationDefault, cert } from 'firebase-admin/app';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';

// --- adjust these two lines ---
const serviceAccount = JSON.parse(await Bun.file('./serviceAccount.json').text());
const COLLECTION = 'locustObservations';   // your collection name
// ------------------------------

initializeApp({ credential: cert(serviceAccount) });
const db = getFirestore();

(async () => {
  const snapshot = await db.collection(COLLECTION).get();

  for (const doc of snapshot.docs) {
    const data = doc.data();
    const raw = data.raw;

    if (!raw || typeof raw !== 'object') continue;          // no nested map, skip

    const updates = { ...raw, raw: FieldValue.delete() };   // promote & remove
    await doc.ref.update(updates);

    console.log(`✔︎ Flattened ${doc.id}`);
  }

  console.log('🎉  Finished promoting all raw fields');
  process.exit(0);
})();

