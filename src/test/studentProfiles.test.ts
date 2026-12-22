import { describe, expect, it } from 'vitest';
import type { Student } from '@/data/students';
import { mergeBatchStudents, normalizeLinkedInUrl, type BatchProfile } from '@/lib/studentProfiles';

const photoUrl = (path: string | null | undefined) => (path ? `https://cdn.test/${path}` : undefined);

const placeholders = (prefix: string, count = 30): Student[] =>
  Array.from({ length: count }, (_, i) => ({
    id: i + 1,
    name: '',
    rollNo: `UNITM${prefix}${String(i + 1).padStart(3, '0')}`,
    bio: '',
  }));

const profile = (overrides: Partial<BatchProfile>): BatchProfile => ({
  registration_number: 'UNITM220001',
  student_name: 'Someone',
  quote: 'A quote.',
  photo_path: null,
  linkedin_url: null,
  ...overrides,
});

describe('mergeBatchStudents', () => {
  it('fills a future batch with registered students only, in roll order', () => {
    const merged = mergeBatchStudents(
      placeholders('22'),
      [
        profile({ registration_number: 'UNITM220011', student_name: 'Bikash Das', quote: 'Keep going.' }),
        profile({ registration_number: 'UNITM220003', student_name: 'Asha Kumari', linkedin_url: 'https://www.linkedin.com/in/asha' }),
      ],
      photoUrl,
    );
    expect(merged.map((s) => [s.name, s.rollNo])).toEqual([
      ['Asha Kumari', 'UNITM220003'],
      ['Bikash Das', 'UNITM220011'],
    ]);
    expect(merged[0].linkedin).toBe('https://www.linkedin.com/in/asha');
    expect(merged[1].bio).toBe('Keep going.');
    expect(new Set(merged.map((s) => s.rollNo)).size).toBe(2);
  });

  it('keeps every named built-in student and their own bio, adding uploaded photo and LinkedIn', () => {
    const builtIn: Student[] = [
      { id: 1, name: 'Amaresh Sundaray', rollNo: 'UNITM21001', photo: '/a.jpg', bio: 'Original bio', isTopper: true },
      { id: 9, name: 'Biswa Ranjan Mohapatra', rollNo: 'UNITM21009', photo: '/b.jpg', bio: 'Creator bio' },
    ];
    const merged = mergeBatchStudents(
      builtIn,
      [profile({ registration_number: 'UNITM210009', student_name: 'Biswa R', quote: 'Random', photo_path: 'uid/p.jpg', linkedin_url: 'https://www.linkedin.com/in/biswa' })],
      photoUrl,
    );
    expect(merged).toHaveLength(2);
    expect(merged[0]).toEqual(builtIn[0]);
    expect(merged[1]).toMatchObject({
      name: 'Biswa Ranjan Mohapatra',
      rollNo: 'UNITM21009',
      bio: 'Creator bio',
      photo: 'https://cdn.test/uid/p.jpg',
      linkedin: 'https://www.linkedin.com/in/biswa',
    });
  });

  it('keeps the built-in photo when the student has not uploaded one', () => {
    const merged = mergeBatchStudents(
      [{ id: 2, name: 'Aryabrata Panda', rollNo: 'UNITM21002', photo: '/arya.jpg' }],
      [profile({ registration_number: 'UNITM210002' })],
      photoUrl,
    );
    expect(merged[0].photo).toBe('/arya.jpg');
  });

  it('shows registered students even when the batch has no built-in list', () => {
    const merged = mergeBatchStudents([], [profile({ registration_number: 'UNITM250030', student_name: 'Last Roll' })], photoUrl);
    expect(merged).toEqual([
      expect.objectContaining({ name: 'Last Roll', rollNo: 'UNITM250030', bio: 'A quote.' }),
    ]);
  });
});

describe('normalizeLinkedInUrl', () => {
  it.each([
    ['https://www.linkedin.com/in/asha-kumari', 'https://www.linkedin.com/in/asha-kumari'],
    ['linkedin.com/in/asha-kumari/', 'https://linkedin.com/in/asha-kumari'],
    ['http://in.linkedin.com/in/asha_k?utm_source=share', 'https://in.linkedin.com/in/asha_k'],
    ['  www.linkedin.com/in/asha-kumari  ', 'https://www.linkedin.com/in/asha-kumari'],
    ['', ''],
  ])('accepts %s', (input, expected) => {
    expect(normalizeLinkedInUrl(input)).toBe(expected);
  });

  it.each([
    'https://evil.example.com/in/asha',
    'https://linkedin.com.evil.com/in/asha',
    'https://www.linkedin.com/company/acme',
    'javascript:alert(1)',
    'https://www.linkedin.com/in/a',
  ])('rejects %s', (input) => {
    expect(normalizeLinkedInUrl(input)).toBeNull();
  });
});
