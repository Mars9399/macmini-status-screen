const $ = (id) => document.getElementById(id);
let state = null;

$("display-btn").addEventListener("click", () => {
  const enabled = !(state && state.display.enabled);
  post("/api/display", { enabled, port: $("port").value });
});

$("headless-btn").addEventListener("click", () => {
  const enabled = !(state && state.headless.enabled);
  post("/api/headless", { enabled });
});

async function post(url, body) {
  const response = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  render(await response.json());
}

function ring(id, pct) {
  const node = $(id);
  const value = Math.max(0, Math.min(100, Number(pct) || 0));
  node.style.setProperty("--p", `${value * 3.6}deg`);
  node.querySelector("b").textContent = `${Math.round(value)}%`;
}

function render(data) {
  state = data;
  const stats = data.stats || {};
  if (!stats.host) return;
  $("host").textContent = stats.host;
  $("model").textContent = stats.model || "";
  $("uptime").textContent = stats.uptime || "";
  $("s-host").textContent = stats.host;
  $("s-up").textContent = stats.uptime || "";
  ring("r-cpu", stats.cpu);
  ring("r-mem", stats.mem_pct);
  ring("r-disk", stats.disk_pct);
  $("s-down").textContent = `↓ ${stats.down} Mbps`;
  $("s-up").textContent = `↑ ${stats.up} Mbps`;
  $("s-io").textContent = `读 ${stats.disk_read} / 写 ${stats.disk_write} MB/s`;
  const thermal = stats.thermal == null ? "--" : stats.thermal;
  $("s-load").textContent = `负载 ${stats.load[0]} · 热度 ${thermal}`;

  $("cpu").textContent = `${stats.cpu}%`;
  $("freq").textContent = stats.freq
    ? `${stats.freq} MHz · 负载 ${stats.load.join(" ")}`
    : `负载 ${stats.load.join(" ")}`;
  $("cores").replaceChildren(
    ...(stats.cores || []).map((value) => {
      const bar = document.createElement("span");
      bar.style.height = `${Math.max(4, value)}%`;
      bar.title = `${value}%`;
      return bar;
    })
  );
  $("mem").textContent = `${stats.mem_pct}%`;
  $("mem-detail").textContent = `${stats.mem_used} / ${stats.mem_total} · 交换 ${stats.swap_pct}% · 压力 ${stats.pressure}`;
  $("disk").textContent = `${stats.disk_pct}%`;
  $("net").textContent = `已用 ${stats.disk_used} · 可用 ${stats.disk_free} · ↓ ${stats.down} Mbps · ↑ ${stats.up} Mbps`;

  $("procs").replaceChildren(
    ...(stats.top || []).map((proc) => {
      const row = document.createElement("tr");
      row.innerHTML = `<td>${proc.name}</td><td>${proc.cpu}%</td><td>${proc.mem}%</td>`;
      return row;
    })
  );

  const select = $("port");
  const current = select.value || data.display.port || (data.ports[0] || "");
  select.replaceChildren(
    ...data.ports.map((port) => {
      const option = document.createElement("option");
      option.value = port;
      option.textContent = port;
      option.selected = port === current;
      return option;
    })
  );
  if (!data.ports.length) {
    const option = document.createElement("option");
    option.textContent = "未发现串口";
    select.append(option);
  }

  const on = data.display.enabled;
  $("display-btn").textContent = on ? "停止显示" : "开始显示";
  $("display-btn").classList.toggle("on", on);
  const fail = data.display.fails ? ` · 失败 ${data.display.fails}` : "";
  $("display-status").textContent = data.display.error
    ? data.display.error
    : on
      ? `已发送 ${data.display.frames} 帧${fail}`
      : "未连接";

  const head = data.headless.enabled;
  $("headless-btn").textContent = head ? "关闭保持运行" : "开启保持运行";
  $("headless-btn").classList.toggle("on", head);
  const id = data.headless.displayId != null ? `显示器 ${data.headless.displayId}` : "虚拟显示器未创建";
  $("headless-status").textContent = data.headless.error
    ? data.headless.error
    : head
      ? `${id} · 睡眠断言 ${data.headless.assertions}`
      : "未开启";
}

async function tick() {
  try {
    const response = await fetch("/api/status");
    render(await response.json());
  } catch (err) {
    $("display-status").textContent = "控制程序无响应";
  }
}

tick();
setInterval(tick, 2000);
