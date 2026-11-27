import type { Metadata } from "next";
import { AcceptInvitation } from "../../features/accept-invitation";

export const metadata: Metadata = { title: "Helpdesk | 팀원 초대" };

export default function InvitationPage() {
  return <AcceptInvitation />;
}
