import type { Metadata } from "next";
import { CustomerReplyReturn } from "../../../features/customer-reply-return";

export const metadata: Metadata = {
  title: "Helpdesk | 상담 답변 확인",
  referrer: "no-referrer",
  robots: { index: false, follow: false },
};

export default function CustomerReplyPage() {
  return <CustomerReplyReturn />;
}
