(function () {
  function openDb() {
    return new Promise((resolve, reject) => {
      const request = indexedDB.open('mackl', 3);
      request.onupgradeneeded = () => {
        const db = request.result;
        if (!db.objectStoreNames.contains('alerts')) db.createObjectStore('alerts');
        if (!db.objectStoreNames.contains('keys')) db.createObjectStore('keys');
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
  }
  const read = (db, id) => db[String(id)] || { count: 0, alerts: [] };
  function addAlert(db, alert) {
    const id = String(alert.mac.id);
    const value = read(db, id);
    db[id] = { count: value.count + 1, alerts: [alert, ...value.alerts].slice(0, 3) };
    return db;
  }
  function clearMac(db, id) {
    const next = { ...db };
    next[String(id)] = { count: 0, alerts: read(db, id).alerts };
    return next;
  }
  function total(db) { return Object.values(db).reduce((sum, value) => sum + (value.count || 0), 0); }
  async function readAlerts() {
    const db = await openDb();
    // Values are {count, alerts} stored under the Mac id: read keys with the values (values carry no id).
    return new Promise((resolve, reject) => {
      const result = {};
      const request = db.transaction('alerts').objectStore('alerts').openCursor();
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor) { resolve(result); return; }
        result[String(cursor.key)] = cursor.value;
        cursor.continue();
      };
      request.onerror = () => reject(request.error);
    });
  }
  self.MacklAlerts = { openDb, readAlerts, addAlert, clearMac, total };
}());
