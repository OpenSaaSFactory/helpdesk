import { Headphones } from "lucide-react";

export function HelpdeskBrand() {
  return (
    <div className="brand" aria-label="Helpdesk">
      <span className="brand-mark"><Headphones size={19} aria-hidden="true" /></span>
      <span>Helpdesk</span>
    </div>
  );
}
