import { BadRequestException, ExecutionContext } from '@nestjs/common';
import { PrismaService } from '../../../prisma.service';
import { ShopPackageGuard } from './shop-package.guard';

describe('ShopPackageGuard', () => {
  const findUnique = jest.fn();
  const prisma = { tokenPackage: { findUnique } } as unknown as PrismaService;
  const guard = new ShopPackageGuard(prisma);
  const context = (packageId?: string, body?: { packageId: string }) => ({
    switchToHttp: () => ({ getRequest: () => ({ params: { packageId }, body }) }),
  }) as unknown as ExecutionContext;

  it.each(['PTN Premium Pass', 'ptn premium PASS', 'Monthly Pass'])(
    'rejects a retired %s package even when active', async (name) => {
      findUnique.mockResolvedValue({ name, isActive: true });
      await expect(guard.canActivate(context('pass-id'))).rejects.toBeInstanceOf(BadRequestException);
    },
  );
  it('accepts an active coin package supplied for voucher validation', async () => {
    findUnique.mockResolvedValue({ name: '3 coin', isActive: true });
    await expect(guard.canActivate(context(undefined, { packageId: 'coin-id' }))).resolves.toBe(true);
    expect(findUnique).toHaveBeenLastCalledWith({ where: { id: 'coin-id' } });
  });
  it.each([null, { name: '1 coin', isActive: false }])('rejects unavailable packages', async (pkg) => {
    findUnique.mockResolvedValue(pkg);
    await expect(guard.canActivate(context('coin-id'))).rejects.toBeInstanceOf(BadRequestException);
  });
  it('rejects malformed package IDs', async () => {
    await expect(guard.canActivate(context())).rejects.toBeInstanceOf(BadRequestException);
  });
});
