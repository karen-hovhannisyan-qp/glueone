import nodemailer from 'nodemailer';

/** Sends plain-text email over SMTP_URL (e.g. smtps://user:pass@smtp.example.com:465). Without it, logs instead. */
export function createMailer({ smtpUrl, from }, log = console) {
  const transport = smtpUrl ? nodemailer.createTransport(smtpUrl) : null;
  const sent = [];
  return {
    sent, // last messages, for tests and local development
    async send(to, subject, text) {
      sent.push({ to, subject, text });
      if (sent.length > 50) sent.shift();
      if (!transport) {
        log.info?.({ to, subject }, 'mail (SMTP_URL not set, not sent)');
        return;
      }
      await transport.sendMail({ from, to, subject, text });
    },
  };
}
