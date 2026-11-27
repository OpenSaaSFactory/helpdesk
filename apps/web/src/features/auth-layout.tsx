import { Headphones } from "lucide-react";
import type { ReactNode } from "react";
import { HelpdeskBrand } from "./brand";

export function AuthLayout({ title, description, children }: {
  title: string;
  description?: string;
  children: ReactNode;
}) {
  return (
    <main className="signin-layout">
      <div className="signin-brand-pane">
        <HelpdeskBrand />
        <div className="signin-mark" aria-hidden="true"><Headphones /></div>
      </div>
      <div className="signin-form-pane">
        <section className="signin-card" aria-labelledby="auth-heading">
          <div className="signin-mobile-brand"><HelpdeskBrand /></div>
          <h1 id="auth-heading">{title}</h1>
          {description && <p>{description}</p>}
          {children}
        </section>
      </div>
    </main>
  );
}
