import { Controller, Headers, HttpCode, Post, Query, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { timingSafeEqual } from 'crypto';
import { ExamService } from './exam.service';

/**
 * Server-to-server trigger that finishes IN_PROGRESS attempts of tryouts whose scheduledEnd has passed.
 * Not behind the user AuthGuard: it is called by team-backend with EXAM_SWEEP_SECRET in the x-sweep-secret header.
 */
@Controller('exam')
export class ExamSweepController {
  constructor(private readonly examService: ExamService) {}

  @Post('sweep-expired')
  @HttpCode(200)
  async sweepExpired(
    @Headers('x-sweep-secret') secret: string | undefined,
    @Query('tryOutId') tryOutId?: string,
  ) {
    const expected = process.env.EXAM_SWEEP_SECRET;
    if (!expected) {
      throw new ServiceUnavailableException('EXAM_SWEEP_SECRET belum diset.');
    }
    const given = Buffer.from(secret ?? '');
    const want = Buffer.from(expected);
    if (given.length !== want.length || !timingSafeEqual(given, want)) {
      throw new UnauthorizedException();
    }
    const finished = await this.examService.autoGradeExpiredAttempts(undefined, tryOutId || undefined);
    return { finished };
  }
}
