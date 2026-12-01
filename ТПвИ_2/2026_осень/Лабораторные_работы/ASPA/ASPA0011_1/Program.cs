using Serilog;
using System.Collections;

var builder = WebApplication.CreateBuilder(args);

Log.Logger = new LoggerConfiguration()
    .ReadFrom.Configuration(builder.Configuration)
    .CreateLogger();

builder.Host.UseSerilog();

builder.Services.AddControllersWithViews();

builder.Services.AddSingleton<ASPA0011_1.Services.ChannelService>();

var app = builder.Build();

if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}

app.UseHttpsRedirection();
app.UseRouting();

app.UseAuthorization();

app.MapStaticAssets();

app.MapControllerRoute(
    name: "default",
    pattern: "{controller=Home}/{action=Index}/{id?}")
    .WithStaticAssets();

app.Run();


// /channels 
// { "command": "new", "name": "Test", "description": "Test", "state": "ACTIVE" }  POST

// /queue
// { "id": "ID", "command": "enqueue", "data": "Привет" }   добавить POST
// { "id": "ID", "command": "peek" }  посмотреть POST
// { "id": "ID", "command": "dequeue" }  извлечь POST

// /channels/00000
// Error-лога GET

// /channels
// { "command": "close", "id": "ID" }  Warning-лога PUT
// { "command": "del", "id": "ID" }  DELETE