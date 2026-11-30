import { Module } from '@nestjs/common';
import { ExamService } from './exam.service';
import { ExamController } from './exam.controller';
import { ExamSweepController } from './exam-sweep.controller';
import { IrtModule } from '../irt/irt.module';

@Module({
  imports: [IrtModule],
  controllers: [ExamController, ExamSweepController],
  providers: [ExamService],
  exports: [ExamService],
})
export class ExamModule {}
