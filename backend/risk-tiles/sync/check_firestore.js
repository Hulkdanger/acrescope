const admin = require("firebase-admin");
admin.initializeApp({ credential: admin.credential.applicationDefault() });
const db = admin.firestore();
async function run() {
  const snapshot = await db.collection("riskTiles").orderBy("timestamp", "desc").limit(1).get();
  if (snapshot.empty) { console.log("No tiles found"); }
  else { snapshot.forEach(doc => console.log(doc.id, "=>", doc.data().grid_date, doc.data().timestamp)); }
}
run().catch(console.error);
