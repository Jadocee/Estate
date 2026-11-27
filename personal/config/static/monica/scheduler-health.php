<?php
// monica-scheduler's healthcheck (stacks/people.yaml). Healthy while the
// hourly reminder run has been recorded within the last 65 minutes: Monica
// stamps crons.last_run each time artisan schedule:work runs a job that is
// due, and send:reminders falls due at the first minute of every hour. So
// this passes only while the loop runs, the database answers and Monica's
// own code works, and a minute after a start, which runs every job never
// recorded. The database is read with the scheduler's own settings, from
// its environment. Nothing is written.
//
// Laravel stores last_run in UTC (config/app.php, timezone), so it is read
// against the database's own UTC clock rather than PHP's.
try {
    $db = new PDO(
        sprintf('mysql:host=%s;port=%s;dbname=%s', getenv('DB_HOST'), getenv('DB_PORT') ?: '3306', getenv('DB_DATABASE')),
        getenv('DB_USERNAME'),
        getenv('DB_PASSWORD'),
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]
    );
    $age = $db->query("SELECT TIMESTAMPDIFF(SECOND, last_run, UTC_TIMESTAMP()) FROM crons WHERE command = 'send:reminders'")->fetchColumn();
} catch (Throwable $e) {
    fwrite(STDERR, "the database did not answer: " . $e->getMessage() . "\n");
    exit(1);
}
if ($age === false || $age === null) {
    fwrite(STDERR, "send:reminders has never run\n");
    exit(1);
}
if ((int) $age > 65 * 60) {
    fwrite(STDERR, "send:reminders last ran " . intdiv((int) $age, 60) . " minutes ago\n");
    exit(1);
}
exit(0);
