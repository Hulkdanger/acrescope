const functions = require("firebase-functions");
const admin = require("firebase-admin");
admin.initializeApp();

exports.registerPushDevice = functions
  .region("us-central1")
  .https.onCall(async (data, context) => {
    // App Check validation
    if (context.app == undefined) {
      throw new functions.https.HttpsError(
        "unauthenticated",
        "The function must be called from an App Check verified app."
      );
    }

    const { installID, fcmToken, latitude, longitude, notificationDistanceKm } =
      data;

    if (!installID || !fcmToken) {
      throw new functions.https.HttpsError(
        "invalid-argument",
        "installID and fcmToken are required."
      );
    }

    const db = admin.firestore();
    await db
      .collection("Push_notifications")
      .doc(installID)
      .set(
        {
          installID,
          fcmToken,
          latitude: latitude ?? 0,
          longitude: longitude ?? 0,
          notificationDistanceKm: notificationDistanceKm ?? 50,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

    return { success: true };
  });
