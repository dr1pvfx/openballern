const field = document.getElementById("url");
field.value = window.location.origin;
const copy = document.getElementById("copy");
copy.onclick = async () => {
    field.select();
    try {
        if (navigator.clipboard) await navigator.clipboard.writeText(field.value);
        else if (!document.execCommand("copy")) throw Error();
        copy.textContent = "Copied";
    } catch { copy.textContent = "Select"; }
    setTimeout(() => { copy.textContent = "Copy"; }, 2000);
};
async function refresh() {
    const status = document.getElementById("status"), live = document.getElementById("live");
    try {
        const response = await fetch("/health", {cache:"no-store", signal:AbortSignal.timeout(6000)});
        if (!response.ok) throw Error();
        const data = await response.json();
        status.classList.add("good");
        live.textContent = "Online · " + data.online + (data.online === 1 ? " rider" : " riders");
    } catch {
        status.classList.remove("good");
        live.textContent = "Server unavailable";
    }
    setTimeout(refresh,10000);
}
refresh();
