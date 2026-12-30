using AskBot.Planner.Service;

// The start on a home server (built with -p:Linux=true): systemd starts, stops and restarts it.
await using var app = PlannerApp.Create();
await app.RunAsync();
