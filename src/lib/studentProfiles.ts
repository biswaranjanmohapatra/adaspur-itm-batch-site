import { supabase } from '@/integrations/supabase/client';
import type { Student } from '@/data/students';

/** Public profile fields of a registered student, as returned by get_batch_profiles. */
export interface BatchProfile {
  registration_number: string;
  student_name: string;
  quote: string | null;
  photo_path: string | null;
  linkedin_url: string | null;
}

export const PHOTO_BUCKET = 'student-photos';
export const MAX_QUOTE_LENGTH = 200;
const MAX_PHOTO_BYTES = 2 * 1024 * 1024;
const PHOTO_MAX_SIDE = 800;

const LINKEDIN_PATTERN = /^https:\/\/([a-z]{2,3}\.)?linkedin\.com\/in\/[A-Za-z0-9_%-]{3,100}\/?$/;

/**
 * Accepts what students usually paste ("linkedin.com/in/name", "www.linkedin.com/in/name?utm=…",
 * "http://in.linkedin.com/in/name/") and returns the canonical https link, '' for an empty input,
 * or null when it is not a LinkedIn profile link.
 */
export function normalizeLinkedInUrl(input: string): string | null {
  const trimmed = input.trim();
  if (!trimmed) return '';
  let url: URL;
  try {
    url = new URL(/^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`);
  } catch {
    return null;
  }
  const host = url.hostname.toLowerCase();
  const match = url.pathname.match(/^\/in\/([A-Za-z0-9_%-]{3,100})\/?$/);
  if (!match || !/^([a-z]{2,3}\.)?linkedin\.com$/.test(host)) return null;
  const canonical = `https://${host}/in/${match[1]}`;
  return LINKEDIN_PATTERN.test(canonical) ? canonical : null;
}

export function photoPublicUrl(path: string | null | undefined): string | undefined {
  if (!path) return undefined;
  return supabase.storage.from(PHOTO_BUCKET).getPublicUrl(path).data.publicUrl;
}

/** "UNITM220007" / "UNITM22007" → { prefix: "UNITM22", roll: 7 } */
function parseRoll(value: string): { prefix: string; roll: number } | null {
  const match = value.toUpperCase().match(/^(UNITM\d{2})(\d{3,4})$/);
  return match ? { prefix: match[1], roll: parseInt(match[2], 10) } : null;
}

function rollKey(value: string): string | null {
  const parsed = parseRoll(value);
  return parsed ? `${parsed.prefix}-${parsed.roll}` : null;
}

/**
 * Combines a batch's built-in student list with the students who registered.
 *
 * - A registered student fills their roll-number slot: their name and quote are used where the
 *   built-in entry has none, and an uploaded photo replaces the built-in one.
 * - Every registered student's LinkedIn link is added.
 * - Empty placeholder slots that nobody has registered for are left out.
 */
export function mergeBatchStudents(
  builtIn: Student[],
  profiles: BatchProfile[],
  photoUrl: (path: string | null | undefined) => string | undefined = photoPublicUrl,
): Student[] {
  const byRoll = new Map<string, BatchProfile>();
  for (const profile of profiles) {
    const key = rollKey(profile.registration_number);
    if (key) byRoll.set(key, profile);
  }

  const merged: Student[] = [];
  const used = new Set<string>();

  for (const student of builtIn) {
    const key = rollKey(student.rollNo);
    const profile = key ? byRoll.get(key) : undefined;
    if (key && profile) used.add(key);
    if (!profile) {
      if (student.name) merged.push(student);
      continue;
    }
    merged.push({
      ...student,
      name: student.name || profile.student_name,
      rollNo: student.name ? student.rollNo : profile.registration_number,
      bio: student.bio || profile.quote || undefined,
      photo: photoUrl(profile.photo_path) ?? student.photo,
      linkedin: profile.linkedin_url ?? undefined,
    });
  }

  let nextId = Math.max(0, ...builtIn.map((s) => s.id)) + 1;
  for (const profile of profiles) {
    const key = rollKey(profile.registration_number);
    if (key && used.has(key)) continue;
    merged.push({
      id: nextId++,
      name: profile.student_name,
      rollNo: profile.registration_number,
      bio: profile.quote ?? undefined,
      photo: photoUrl(profile.photo_path),
      linkedin: profile.linkedin_url ?? undefined,
    });
  }

  return merged.sort((a, b) => (parseRoll(a.rollNo)?.roll ?? 0) - (parseRoll(b.rollNo)?.roll ?? 0));
}

export async function fetchBatchProfiles(batchId: string): Promise<BatchProfile[]> {
  const { data, error } = await supabase.rpc('get_batch_profiles', { _batch_id: batchId });
  if (error) throw error;
  return (data ?? []) as BatchProfile[];
}

export async function drawRandomQuote(): Promise<string> {
  const { data, error } = await supabase.rpc('random_student_quote');
  if (error) throw error;
  return data;
}

export async function saveMyProfile(input: { quote: string; linkedinUrl: string; photoPath: string | null }) {
  const { data, error } = await supabase.rpc('update_my_profile', {
    _quote: input.quote,
    _linkedin_url: input.linkedinUrl,
    // The function treats an empty string as "no photo".
    _photo_path: input.photoPath ?? '',
  });
  if (error) throw error;
  return data;
}

function loadImage(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      URL.revokeObjectURL(url);
      resolve(img);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error('That file could not be read as an image.'));
    };
    img.src = url;
  });
}

/** Shrinks large photos (phone cameras) to at most 800 px on the long side, as JPEG. */
async function prepareImage(file: File): Promise<Blob> {
  const img = await loadImage(file);
  const scale = Math.min(1, PHOTO_MAX_SIDE / Math.max(img.naturalWidth, img.naturalHeight));
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(img.naturalWidth * scale));
  canvas.height = Math.max(1, Math.round(img.naturalHeight * scale));
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Your browser could not process that image.');
  ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.85));
  if (!blob) throw new Error('Your browser could not process that image.');
  return blob;
}

export function validatePhotoFile(file: File): string | null {
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type)) {
    return 'Please choose a JPG, PNG or WebP image.';
  }
  if (file.size > 15 * 1024 * 1024) {
    return 'That image is too large. Please choose one under 15 MB.';
  }
  return null;
}

/** Uploads a new photo into the student's own folder and returns its storage path. */
export async function uploadMyPhoto(userId: string, file: File): Promise<string> {
  const problem = validatePhotoFile(file);
  if (problem) throw new Error(problem);
  const blob = await prepareImage(file);
  if (blob.size > MAX_PHOTO_BYTES) throw new Error('That image is still over 2 MB after resizing. Try another photo.');
  const path = `${userId}/photo-${Date.now()}.jpg`;
  const { error } = await supabase.storage.from(PHOTO_BUCKET).upload(path, blob, {
    contentType: 'image/jpeg',
    cacheControl: '31536000',
    upsert: false,
  });
  if (error) throw error;
  return path;
}

export async function deletePhoto(path: string) {
  await supabase.storage.from(PHOTO_BUCKET).remove([path]);
}
