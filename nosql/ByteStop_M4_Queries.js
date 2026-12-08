// =====================================================================
// ByteStop Computer Shop - Community Database System
// DBSYS32 Final Project | Milestone 4: NoSQL on MongoDB Atlas
// File: ByteStop_M4_Queries.js
//
// Database: bytestop_nosql      Collections: customer_feedback, activity_logs
//
// How to run: open MongoDB Compass, connect to your Atlas cluster, click the
// ">_ MONGOSH" bar at the bottom, then paste one STEP at a time and press
// Enter. Take a screenshot of each result for ByteStop_M4_Evidence.pdf.
// (Or run it all: mongosh "mongodb+srv://<user>:********@<cluster>/" --file ByteStop_M4_Queries.js)
//
// Security: no password or full connection string is stored in this file.
//
// EMBED vs REFERENCE
//  * Embedded: the customer's name, the PC code/type, the issue details
//    (category, severity, status, resolution) and the tags array live inside
//    each feedback document, because they are always shown together with the
//    feedback and an old review should keep the names it had at the time.
//  * Referenced: customer.customer_id and pc.pc_id point to the MySQL tables
//    customers and pcs, which stay the "source of truth" for members, PCs,
//    money and balances. Money never goes to MongoDB.
// =====================================================================

use('bytestop_nosql');

// ---------------------------------------------------------------------
// STEP 1  Create the collections with validation rules and indexes
// ---------------------------------------------------------------------
db.customer_feedback.drop();
db.activity_logs.drop();

db.createCollection('customer_feedback', {
  validator: {
    $jsonSchema: {
      bsonType: 'object',
      required: ['type', 'customer', 'createdAt'],
      properties: {
        type:     { enum: ['review', 'issue', 'suggestion'] },
        rating:   { bsonType: ['int', 'long', 'double'], minimum: 1, maximum: 5 },
        comment:  { bsonType: 'string', maxLength: 1000 },
        tags:     { bsonType: 'array', items: { bsonType: 'string' } },
        customer: { bsonType: 'object', required: ['name', 'member'] },
        pc:       { bsonType: 'object' },
        issue: {
          bsonType: 'object',
          required: ['category', 'status'],
          properties: {
            category: { enum: ['hardware', 'internet', 'software', 'printer', 'cleanliness', 'staff', 'other'] },
            severity: { enum: ['low', 'medium', 'high'] },
            status:   { enum: ['open', 'resolved'] }
          }
        },
        createdAt: { bsonType: 'date' }
      }
    }
  }
});
db.customer_feedback.createIndex({ type: 1, createdAt: -1 });
db.customer_feedback.createIndex({ 'customer.customer_id': 1 });

db.createCollection('activity_logs', {
  validator: { $jsonSchema: { bsonType: 'object', required: ['action', 'createdAt'],
    properties: { action: { bsonType: 'string' }, createdAt: { bsonType: 'date' } } } }
});
db.activity_logs.createIndex({ action: 1, createdAt: -1 });
// TTL index: logs older than one year are deleted automatically
db.activity_logs.createIndex({ createdAt: 1 }, { expireAfterSeconds: 31536000, name: 'ttl_one_year' });

// ---------------------------------------------------------------------
// STEP 2  insertMany: 15 feedback documents
// Reviews have rating + tags; issues have an embedded "issue" sub-document;
// suggestions have neither. Walk-ins have no customer_id; some have no PC.
// ---------------------------------------------------------------------
const jessa  = { staff_id: 2, name: 'Jessa Mae Alcos' };
const ronald = { staff_id: 3, name: 'Ronald Cabahug' };
const kim    = { staff_id: 4, name: 'Kimberly Sanchez' };

db.customer_feedback.insertMany([
  { type: 'review', rating: 5, comment: 'Smooth kaayo ang gaming PC, walay lag sa Valorant.',
    tags: ['fast internet', 'good price'],
    customer: { customer_id: 1, name: 'Kyle Andrei Ompad', member: true },
    pc: { pc_id: 7, code: 'PC-07', type: 'Gaming' }, recordedBy: jessa, createdAt: new Date('2026-12-01T03:45:00Z') },
  { type: 'review', rating: 4, comment: 'Nice booth for streaming. Mic is a bit low.',
    tags: ['clean area'],
    customer: { customer_id: 2, name: 'Princess Joy Tabura', member: true },
    pc: { pc_id: 11, code: 'PC-11', type: 'Streaming' }, recordedBy: ronald, createdAt: new Date('2026-12-02T13:10:00Z') },
  { type: 'issue', comment: 'Headset on PC-06 has no sound on the left side.',
    customer: { name: 'Anonymous', member: false },
    pc: { pc_id: 6, code: 'PC-06', type: 'Regular' },
    issue: { category: 'hardware', severity: 'medium', status: 'open' },
    recordedBy: jessa, createdAt: new Date('2026-12-03T02:20:00Z') },
  { type: 'review', rating: 3, comment: 'Okay ra, pero init kaayo sa hapon.',
    tags: ['hot room', 'friendly staff'],
    customer: { customer_id: 5, name: 'John Lloyd Bacalso', member: true },
    pc: { pc_id: 9, code: 'PC-09', type: 'Gaming' }, recordedBy: jessa, createdAt: new Date('2026-12-03T10:00:00Z') },
  { type: 'issue', comment: 'Printer jammed twice on long bond paper.',
    customer: { customer_id: 4, name: 'Bea Louise Cañete', member: true },
    issue: { category: 'printer', severity: 'high', status: 'resolved',
             resolution: 'Cleaned rollers, loaded new ream', resolvedBy: 'Ronald Cabahug',
             resolvedAt: new Date('2026-12-03T05:00:00Z') },
    recordedBy: ronald, createdAt: new Date('2026-12-03T00:50:00Z') },
  { type: 'suggestion', comment: 'Please add a student discount on weekdays.',
    customer: { name: 'Carlo', member: false }, recordedBy: jessa, createdAt: new Date('2026-12-04T07:30:00Z') },
  { type: 'review', rating: 5, comment: 'Fast printing, friendly cashier.',
    tags: ['friendly staff', 'good price'],
    customer: { customer_id: 3, name: 'Mark Anthony Sumalinog', member: true },
    pc: { pc_id: 2, code: 'PC-02', type: 'Regular' }, recordedBy: jessa, createdAt: new Date('2026-12-05T06:15:00Z') },
  { type: 'review', rating: 2, comment: 'Internet dropped 3 times during my ranked match.',
    tags: ['laggy'],
    customer: { customer_id: 7, name: 'Christian Dave Ybañez', member: true },
    pc: { pc_id: 8, code: 'PC-08', type: 'Gaming' }, recordedBy: ronald, createdAt: new Date('2026-12-01T11:55:00Z') },
  { type: 'issue', comment: 'Wi-Fi very slow after 7 PM.',
    customer: { customer_id: 7, name: 'Christian Dave Ybañez', member: true },
    issue: { category: 'internet', severity: 'high', status: 'resolved',
             resolution: 'ISP replaced the modem', resolvedBy: 'Shop Owner', resolvedAt: new Date('2026-12-02T04:00:00Z') },
    recordedBy: ronald, createdAt: new Date('2026-12-01T12:05:00Z') },
  { type: 'review', rating: 5, comment: 'Best streaming booth in Mandaue, very quiet.',
    tags: ['clean area', 'fast internet'],
    customer: { customer_id: 8, name: 'Rhea Mae Gonzaga', member: true },
    pc: { pc_id: 12, code: 'PC-12', type: 'Streaming' }, recordedBy: kim, createdAt: new Date('2026-12-03T11:10:00Z') },
  { type: 'suggestion', comment: 'Add a water dispenser near the gaming area.',
    customer: { customer_id: 10, name: 'Kristine Joy Labra', member: true },
    recordedBy: jessa, createdAt: new Date('2026-12-04T05:40:00Z') },
  { type: 'issue', comment: 'Keyboard on PC-04 has a stuck spacebar.',
    customer: { name: 'Anonymous', member: false },
    pc: { pc_id: 4, code: 'PC-04', type: 'Regular' },
    issue: { category: 'hardware', severity: 'low', status: 'open' },
    recordedBy: jessa, createdAt: new Date('2026-12-04T03:50:00Z') },
  { type: 'review', rating: 4, comment: 'Good for school work, the chairs are comfortable.',
    tags: ['good price'],
    customer: { customer_id: 10, name: 'Kristine Joy Labra', member: true },
    pc: { pc_id: 1, code: 'PC-01', type: 'Regular' }, recordedBy: jessa, createdAt: new Date('2026-12-04T07:05:00Z') },
  { type: 'issue', comment: 'Floor near PC-10 was sticky.',
    customer: { customer_id: 1, name: 'Kyle Andrei Ompad', member: true },
    pc: { pc_id: 10, code: 'PC-10', type: 'Gaming' },
    issue: { category: 'cleanliness', severity: 'low', status: 'open' },
    recordedBy: kim, createdAt: new Date('2026-12-04T14:40:00Z') },
  { type: 'review', rating: 1, comment: 'Mouse was broken and nobody helped.',
    tags: ['broken peripherals'],
    customer: { name: 'Walk-in student', member: false },
    pc: { pc_id: 3, code: 'PC-03', type: 'Regular' }, recordedBy: kim, createdAt: new Date('2026-12-05T02:30:00Z') }
]);

db.activity_logs.insertMany([
  { action: 'login', staff: jessa, details: { username: 'jessa' }, createdAt: new Date('2026-12-05T00:58:00Z') },
  { action: 'session_start', staff: ronald, details: { session_id: 13, pc: 'PC-05', customer_id: 6, walk_in: false }, createdAt: new Date('2026-12-05T05:00:00Z') },
  { action: 'session_end', staff: ronald, details: { session_id: 13, pc: 'PC-05', minutes: 63, amount: 18.75, method: 'cash' }, createdAt: new Date('2026-12-05T06:03:00Z') },
  { action: 'print_job_added', staff: jessa, details: { job_id: 11, file: 'Reviewer_DBSYS.pdf', paper: 'Short', color: 'Black & White', pages: 12, copies: 5, total: 162 }, createdAt: new Date('2026-12-05T08:00:00Z') },
  { action: 'topup', staff: kim, details: { customer_id: 9, amount: 50, new_balance: 50 }, createdAt: new Date('2026-12-05T07:20:00Z') },
  { action: 'pc_status_change', staff: { staff_id: 1, name: 'Shop Owner' }, details: { pc: 'PC-06', from: 'active', to: 'maintenance' }, createdAt: new Date('2026-12-05T09:30:00Z') }
]);

db.customer_feedback.countDocuments();   // expect 15
db.activity_logs.countDocuments();       // expect 6

// ---------------------------------------------------------------------
// STEP 3  find with a filter: all open issue reports (embedded field)
// ---------------------------------------------------------------------
db.customer_feedback.find({ type: 'issue', 'issue.status': 'open' });

// ---------------------------------------------------------------------
// STEP 4  Comparison operators: low ratings ($lt) and good ratings ($gte)
// ---------------------------------------------------------------------
db.customer_feedback.find({ rating: { $lt: 3 } }, { _id: 0, rating: 1, comment: 1, 'pc.code': 1 });
db.customer_feedback.find({ rating: { $gte: 4 }, createdAt: { $gt: new Date('2026-12-03T00:00:00Z') } },
                          { _id: 0, rating: 1, 'customer.name': 1, createdAt: 1 });

// ---------------------------------------------------------------------
// STEP 5  Logical operators
// $and: Gaming PC reviews below 4 stars
// $or : anything about hardware OR anything tagged "laggy"
// ---------------------------------------------------------------------
db.customer_feedback.find({ $and: [ { 'pc.type': 'Gaming' }, { rating: { $lt: 4 } } ] },
                          { _id: 0, 'pc.code': 1, rating: 1, comment: 1 });
db.customer_feedback.find({ $or: [ { 'issue.category': 'hardware' }, { tags: 'laggy' } ] },
                          { _id: 0, type: 1, comment: 1 });

// ---------------------------------------------------------------------
// STEP 6  Sort: newest feedback first
// ---------------------------------------------------------------------
db.customer_feedback.find({}, { _id: 0, type: 1, 'customer.name': 1, createdAt: 1 }).sort({ createdAt: -1 });

// ---------------------------------------------------------------------
// STEP 7  Pagination with limit and skip: 5 per page, page 1 and page 2
// ---------------------------------------------------------------------
db.customer_feedback.find({}, { _id: 0, type: 1, comment: 1 }).sort({ createdAt: -1 }).limit(5);           // page 1
db.customer_feedback.find({}, { _id: 0, type: 1, comment: 1 }).sort({ createdAt: -1 }).skip(5).limit(5);   // page 2

// ---------------------------------------------------------------------
// STEP 8  updateOne: resolve the headset issue on PC-06
// ---------------------------------------------------------------------
db.customer_feedback.updateOne(
  { type: 'issue', 'pc.code': 'PC-06', 'issue.status': 'open' },
  { $set: { 'issue.status': 'resolved', 'issue.resolution': 'Replaced the headset',
            'issue.resolvedBy': 'Shop Owner', 'issue.resolvedAt': new Date() } }
);
db.customer_feedback.findOne({ 'pc.code': 'PC-06' }, { _id: 0, issue: 1 });

// ---------------------------------------------------------------------
// STEP 9  updateMany: add the tag "needs follow-up" to every review below 3 stars
// ---------------------------------------------------------------------
db.customer_feedback.updateMany({ type: 'review', rating: { $lt: 3 } }, { $addToSet: { tags: 'needs follow-up' } });
db.customer_feedback.find({ tags: 'needs follow-up' }, { _id: 0, rating: 1, tags: 1 });

// ---------------------------------------------------------------------
// STEP 10 deleteOne: remove the anonymous walk-in review (spam check)
// ---------------------------------------------------------------------
db.customer_feedback.deleteOne({ type: 'review', 'customer.name': 'Walk-in student' });
db.customer_feedback.countDocuments();   // expect 14

// ---------------------------------------------------------------------
// STEP 11 Aggregation (used on the app's Reports screen)
// ---------------------------------------------------------------------
// Average rating per PC type
db.customer_feedback.aggregate([
  { $match: { type: 'review', 'pc.type': { $exists: true } } },
  { $group: { _id: '$pc.type', avgRating: { $avg: '$rating' }, reviews: { $sum: 1 } } },
  { $sort: { avgRating: -1 } }
]);
// Most mentioned tags
db.customer_feedback.aggregate([
  { $match: { type: 'review' } }, { $unwind: '$tags' },
  { $group: { _id: '$tags', count: { $sum: 1 } } }, { $sort: { count: -1 } }, { $limit: 5 }
]);

// ---------------------------------------------------------------------
// STEP 12 Validation: this insert is REJECTED because 9 is not a valid rating
// ---------------------------------------------------------------------
db.customer_feedback.insertOne({ type: 'review', rating: 9, customer: { name: 'Test', member: false }, createdAt: new Date() });
