import { CalendarClock } from "lucide-react";

/** Marca un evento que todavía no ocurrió: es un recordatorio que dejó el dueño. */
export function InsigniaProgramado() {
    return (<span className="inline-flex items-center gap-1 rounded-full border border-pine bg-pine-tint px-2 py-0.5 text-xs font-medium text-pine-ink">
      <CalendarClock className="h-3.5 w-3.5" aria-hidden="true"/> Recordatorio programado
    </span>);
}
